import CoreGraphics
import Foundation

public final class DiskNode: Identifiable, @unchecked Sendable {
    public let id = UUID()
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public internal(set) var size: Int64
    public internal(set) var children: [DiskNode]
    public weak var parent: DiskNode?

    init(name: String, path: String, isDirectory: Bool, size: Int64 = 0, children: [DiskNode] = []) {
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.size = size
        self.children = children
    }

    public var isOther: Bool { path.hasSuffix("/…") }
}

public enum DiskTree {
    public static func build(root: String, options: ScanOptions, progress: @escaping @Sendable (Int64) -> Void = { _ in }) async -> DiskNode {
        let node = DiskNode(name: (root as NSString).lastPathComponent, path: root, isDirectory: true)
        let entries = FileScanner.entries(atPath: root)
        let directories = entries.filter { $0.kind == .directory && !options.isExcluded("\(root)/\($0.name)") }
        let counter = ProgressCounter()
        let subtrees = await directories.concurrentMap(width: 6) { entry in
            buildSync(path: "\(root)/\(entry.name)", name: entry.name, options: options, depth: 1) { bytes in
                if let total = counter.add(bytes) { progress(total) }
            }
        }
        let files = entries.filter { $0.kind == .file }.map {
            DiskNode(name: $0.name, path: "\(root)/\($0.name)", isDirectory: false, size: $0.allocatedSize)
        }
        node.children = subtrees + files
        node.size = node.children.reduce(0) { $0 + $1.size }
        prune(node)
        return node
    }

    static func buildSync(path: String, name: String, options: ScanOptions, depth: Int, progress: (Int64) -> Void) -> DiskNode {
        let node = DiskNode(name: name, path: path, isDirectory: true)
        guard !Task.isCancelled else { return node }
        var smallFiles: Int64 = 0
        var children: [DiskNode] = []
        for entry in FileScanner.entries(atPath: path) {
            let childPath = "\(path)/\(entry.name)"
            switch entry.kind {
            case .directory:
                guard !options.isExcluded(childPath) else { continue }
                children.append(buildSync(path: childPath, name: entry.name, options: options, depth: depth + 1, progress: progress))
            case .file:
                if entry.allocatedSize >= 4 << 20 {
                    children.append(DiskNode(name: entry.name, path: childPath, isDirectory: false, size: entry.allocatedSize))
                } else {
                    smallFiles += entry.allocatedSize
                }
            default: break
            }
        }
        progress(smallFiles + children.filter { !$0.isDirectory }.reduce(0) { $0 + $1.size })
        if smallFiles > 0 { children.append(DiskNode(name: "", path: "\(path)/…", isDirectory: false, size: smallFiles)) }
        node.children = children
        node.size = children.reduce(0) { $0 + $1.size }
        return node
    }

    static func prune(_ node: DiskNode) {
        let threshold = max(1 << 20, node.size / 2000)
        var kept: [DiskNode] = []
        var other: Int64 = 0
        for child in node.children {
            if child.size < threshold || child.isOther {
                other += child.size
            } else {
                child.parent = node
                prune(child)
                kept.append(child)
            }
        }
        kept.sort { $0.size > $1.size }
        if other > 0 {
            let rest = DiskNode(name: "", path: "\(node.path)/…", isDirectory: false, size: other)
            rest.parent = node
            kept.append(rest)
        }
        node.children = kept
    }

    public static func remove(_ node: DiskNode) {
        var current = node.parent
        current?.children.removeAll { $0 === node }
        while let ancestor = current {
            ancestor.size -= node.size
            current = ancestor.parent
        }
    }
}

private final class ProgressCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var total: Int64 = 0
    private var reported: Int64 = 0

    func add(_ value: Int64) -> Int64? {
        lock.withLock {
            total += value
            guard total - reported >= 200_000_000 else { return nil }
            reported = total
            return total
        }
    }
}

public struct TreemapRect: Sendable {
    public let index: Int
    public let rect: CGRect
}

public enum Treemap {
    public static func layout(sizes: [Double], in bounds: CGRect) -> [TreemapRect] {
        let total = sizes.reduce(0, +)
        guard total > 0, bounds.width > 0, bounds.height > 0 else { return [] }
        let scale = Double(bounds.width * bounds.height) / total
        let items = sizes.enumerated().filter { $0.element > 0 }.map { (index: $0.offset, area: $0.element * scale) }
        var result: [TreemapRect] = []
        var remaining = bounds
        var row: [(index: Int, area: Double)] = []
        var queue = items[...]

        func worst(_ row: [(index: Int, area: Double)], side: Double) -> Double {
            let sum = row.reduce(0) { $0 + $1.area }
            guard let maxArea = row.map(\.area).max(), let minArea = row.map(\.area).min(), sum > 0, minArea > 0 else { return .infinity }
            return max(side * side * maxArea / (sum * sum), (sum * sum) / (side * side * minArea))
        }

        func place(_ row: [(index: Int, area: Double)]) {
            let sum = row.reduce(0) { $0 + $1.area }
            if remaining.width >= remaining.height {
                let width = sum / Double(remaining.height)
                var y = remaining.minY
                for item in row {
                    let height = item.area / width
                    result.append(TreemapRect(index: item.index, rect: CGRect(x: remaining.minX, y: y, width: width, height: height)))
                    y += height
                }
                remaining = CGRect(x: remaining.minX + width, y: remaining.minY, width: max(0, remaining.width - width), height: remaining.height)
            } else {
                let height = sum / Double(remaining.width)
                var x = remaining.minX
                for item in row {
                    let width = item.area / height
                    result.append(TreemapRect(index: item.index, rect: CGRect(x: x, y: remaining.minY, width: width, height: height)))
                    x += width
                }
                remaining = CGRect(x: remaining.minX, y: remaining.minY + height, width: remaining.width, height: max(0, remaining.height - height))
            }
        }

        while let next = queue.first {
            let side = Double(min(remaining.width, remaining.height))
            if row.isEmpty || worst(row + [next], side: side) <= worst(row, side: side) {
                row.append(next)
                queue = queue.dropFirst()
            } else {
                place(row)
                row = []
            }
        }
        if !row.isEmpty { place(row) }
        return result
    }
}
