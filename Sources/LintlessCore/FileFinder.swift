import CryptoKit
import Foundation

public enum FileFinder {
    static let skipped: Set<String> = [".git", "node_modules", ".Trash", ".build", "DerivedData", "Pods", ".venv", ".cache", ".npm"]

    public static var defaultRoots: [String] { [FileScanner.home] }

    static func shouldDescend(_ path: String, _ entry: DirEntry, options: ScanOptions) -> Bool {
        guard entry.kind == .directory, !skipped.contains(entry.name), !FileScanner.isPackage(entry.name) else { return false }
        if options.isExcluded(path) { return false }
        let home = FileScanner.home
        return path != "\(home)/Library"
    }

    public static func largeFiles(roots: [String], minimumSize: Int64, options: ScanOptions) async -> [CleanItem] {
        let groups = await roots.concurrentMap { root in
            var items: [CleanItem] = []
            FileScanner.walk(root, isCancelled: { Task.isCancelled }) { path, entry, _ in
                if entry.kind == .file, entry.allocatedSize >= minimumSize, !options.isExcluded(path) {
                    items.append(CleanItem(path: path, size: entry.allocatedSize, modified: entry.modified, recommended: false))
                }
                return shouldDescend(path, entry, options: options) ? .yes : .no
            }
            return items
        }
        return groups.flatMap { $0 }.sorted { $0.size > $1.size }
    }

    public struct DuplicateSet: Identifiable, Sendable {
        public let id: String
        public let files: [CleanItem]
        public var wasted: Int64 { files.dropFirst().reduce(0) { $0 + $1.size } }
    }

    public static func duplicates(roots: [String], minimumSize: Int64, options: ScanOptions) async -> [DuplicateSet] {
        var bySize: [Int64: [CleanItem]] = [:]
        var seen = Set<String>()
        for root in roots {
            FileScanner.walk(root, isCancelled: { Task.isCancelled }) { path, entry, _ in
                if entry.kind == .file, entry.allocatedSize >= minimumSize, !options.isExcluded(path), seen.insert(path).inserted {
                    bySize[entry.allocatedSize, default: []].append(CleanItem(path: path, size: entry.allocatedSize, modified: entry.modified, recommended: false))
                }
                return shouldDescend(path, entry, options: options) ? .yes : .no
            }
        }
        let candidates = bySize.values.filter { $0.count > 1 }
        let sets = await candidates.concurrentMap { files -> [DuplicateSet] in
            if Task.isCancelled { return [] }
            let byHead = Dictionary(grouping: files) { hash(path: $0.path, limit: 64 * 1024) ?? UUID().uuidString }
            return byHead.values.filter { $0.count > 1 }.flatMap { group -> [DuplicateSet] in
                let byFull = Dictionary(grouping: group) { hash(path: $0.path, limit: nil) ?? UUID().uuidString }
                return byFull.compactMap { digest, same in
                    guard same.count > 1 else { return nil }
                    let ordered = same.sorted { ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) }
                    let marked = ordered.enumerated().map { index, item in
                        CleanItem(path: item.path, size: item.size, modified: item.modified, recommended: index > 0)
                    }
                    return DuplicateSet(id: digest, files: marked)
                }
            }
        }
        return sets.flatMap { $0 }.sorted { $0.wasted > $1.wasted }
    }

    public static func hash(path: String, limit: Int?) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        var remaining = limit ?? .max
        while remaining > 0 {
            let chunk = handle.readData(ofLength: min(1 << 20, remaining))
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            remaining -= chunk.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
