import Darwin
import Foundation

public struct DirEntry: Sendable {
    public enum Kind: Sendable { case file, directory, symlink, other }

    public let name: String
    public let kind: Kind
    public let allocatedSize: Int64
    public let modified: Date
    public let accessed: Date
}

public enum FileScanner {
    public static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "photoslibrary", "musiclibrary", "tvlibrary", "photolibrary",
        "plugin", "kext", "xcarchive", "fcpbundle", "logicx", "band", "imovielibrary",
    ]

    public static func entries(atPath path: String) -> [DirEntry] {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(bitPattern: Int32(bitPattern: ATTR_CMN_RETURNED_ATTRS))
            | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_OBJTYPE)
            | attrgroup_t(ATTR_CMN_MODTIME) | attrgroup_t(ATTR_CMN_ACCTIME)
        request.fileattr = attrgroup_t(ATTR_FILE_ALLOCSIZE)

        let bufferSize = 128 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
        defer { buffer.deallocate() }

        var result: [DirEntry] = []
        while true {
            let count = getattrlistbulk(fd, &request, buffer, bufferSize, UInt64(FSOPT_PACK_INVAL_ATTRS))
            if count <= 0 { break }
            var entry = buffer
            for _ in 0..<count {
                let length = entry.loadUnaligned(as: UInt32.self)
                var cursor = entry + 4 + MemoryLayout<attribute_set_t>.size
                let nameRef = cursor
                let nameOffset = cursor.loadUnaligned(as: Int32.self)
                cursor += MemoryLayout<attrreference_t>.size
                let objectType = cursor.loadUnaligned(as: UInt32.self)
                cursor += MemoryLayout<fsobj_type_t>.size
                let modified = cursor.loadUnaligned(as: Int.self)
                cursor += MemoryLayout<timespec>.size
                let accessed = cursor.loadUnaligned(as: Int.self)
                cursor += MemoryLayout<timespec>.size
                let allocated = cursor.loadUnaligned(as: Int64.self)

                let name = String(cString: (nameRef + Int(nameOffset)).assumingMemoryBound(to: CChar.self))
                let kind: DirEntry.Kind = switch objectType {
                case UInt32(VREG.rawValue): .file
                case UInt32(VDIR.rawValue): .directory
                case UInt32(VLNK.rawValue): .symlink
                default: .other
                }
                result.append(DirEntry(
                    name: name,
                    kind: kind,
                    allocatedSize: kind == .file ? allocated : 0,
                    modified: Date(timeIntervalSince1970: TimeInterval(modified)),
                    accessed: Date(timeIntervalSince1970: TimeInterval(accessed))
                ))
                entry += Int(length)
            }
        }
        return result
    }

    public enum Descend { case yes, no, stop }

    public static func walk(
        _ root: String,
        isCancelled: () -> Bool = { false },
        visit: (_ path: String, _ entry: DirEntry, _ depth: Int) -> Descend
    ) {
        var stack: [(String, Int)] = [(root, 0)]
        while let (dir, depth) = stack.popLast() {
            if isCancelled() { return }
            for entry in entries(atPath: dir) {
                let path = dir == "/" ? "/\(entry.name)" : "\(dir)/\(entry.name)"
                switch visit(path, entry, depth) {
                case .stop: return
                case .no: continue
                case .yes: if entry.kind == .directory { stack.append((path, depth + 1)) }
                }
            }
        }
    }

    public static func allocatedSize(ofPath path: String) -> Int64 {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return 0 }
        guard isDirectory.boolValue else {
            var info = stat()
            return lstat(path, &info) == 0 ? Int64(info.st_blocks) * 512 : 0
        }
        var total: Int64 = 0
        walk(path) { _, entry, _ in
            total += entry.allocatedSize
            return .yes
        }
        return total
    }

    public static func modificationDate(ofPath path: String) -> Date? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
    }

    public static func exists(_ path: String) -> Bool {
        access(path, F_OK) == 0
    }

    public static var home: String { NSHomeDirectory() }

    public static func isPackage(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: ".") else { return false }
        return packageExtensions.contains(name[name.index(after: dot)...].lowercased())
    }
}

public extension Sequence where Element: Sendable {
    func concurrentMap<T: Sendable>(width: Int = 6, _ transform: @escaping @Sendable (Element) async -> T) async -> [T] {
        let items = Array(self)
        return await withTaskGroup(of: (Int, T).self) { group in
            var results = [T?](repeating: nil, count: items.count)
            var next = 0
            for _ in 0..<Swift.min(width, items.count) {
                let index = next
                group.addTask { (index, await transform(items[index])) }
                next += 1
            }
            for await (index, value) in group {
                results[index] = value
                if next < items.count {
                    let index = next
                    group.addTask { (index, await transform(items[index])) }
                    next += 1
                }
            }
            return results.compactMap { $0 }
        }
    }
}
