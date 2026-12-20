import Foundation

public struct CleanItem: Identifiable, Hashable, Sendable, Codable {
    public enum Removal: Hashable, Sendable, Codable {
        case trash
        case brewCleanup
        case brewUninstall(formula: String)
        case simulator(udid: String)
        case macportsReclaim
        case nixGarbage

        public var isBatch: Bool { self == .brewCleanup || self == .macportsReclaim || self == .nixGarbage }
    }

    public var id: String { path }
    public let path: String
    public let name: String
    public let size: Int64
    public let modified: Date?
    public let removal: Removal
    public let recommended: Bool
    public var note: String?

    public init(path: String, name: String? = nil, size: Int64, modified: Date? = nil, removal: Removal = .trash, recommended: Bool = true, note: String? = nil) {
        self.path = path
        self.name = name ?? (path as NSString).lastPathComponent
        self.size = size
        self.modified = modified
        self.removal = removal
        self.recommended = recommended
        self.note = note
    }

    public func with(note: String?) -> CleanItem {
        var copy = self
        copy.note = note
        return copy
    }

    public var isReversible: Bool { removal == .trash }
}

public struct CleanGroup: Identifiable, Sendable, Codable {
    public let kind: CleanKind
    public let id: String
    public let title: String?
    public var items: [CleanItem]

    public var size: Int64 { items.reduce(0) { $0 + $1.size } }

    public init(kind: CleanKind, id: String? = nil, title: String? = nil, items: [CleanItem], sorted: Bool = true) {
        self.kind = kind
        self.id = id ?? kind.rawValue
        self.title = title
        self.items = sorted ? items.sorted { $0.size > $1.size } : items
    }
}

public enum CleanKind: String, CaseIterable, Sendable, Codable {
    case userCaches, logs, crashReports, mailDownloads, oldDownloads, savedStates
    case inactiveProjects, packageCaches, xcodeDerivedData, xcodeDeviceSupport, xcodeArchives, simulators
    case homebrewCleanup, homebrewOrphans, macportsCleanup, nixGarbage
    case largeFiles, duplicates, appLeftovers
}

public struct ScanCache: Codable, Sendable {
    public let date: Date
    public let groups: [CleanGroup]

    public init(date: Date, groups: [CleanGroup]) {
        self.date = date
        self.groups = groups
    }

    static func url(_ name: String) -> URL {
        URL(fileURLWithPath: FileScanner.home).appendingPathComponent("Library/Application Support/Lintless/Scans/\(name).json")
    }

    public static func load(_ name: String) -> ScanCache? {
        guard let data = try? Data(contentsOf: url(name)), let cache = try? JSONDecoder().decode(ScanCache.self, from: data) else { return nil }
        let groups = cache.groups.compactMap { group -> CleanGroup? in
            var group = group
            group.items.removeAll { $0.removal == .trash && !FileScanner.exists($0.path) }
            return group.items.isEmpty ? nil : group
        }
        return ScanCache(date: cache.date, groups: groups)
    }

    public func save(_ name: String) {
        let url = Self.url(name)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

public struct RemovalReport: Sendable {
    public var freed: Int64 = 0
    public var removed: [String] = []
    public var failures: [(path: String, reason: String)] = []

    public init() {}
}

public enum Remover {
    public static func remove(_ items: [CleanItem]) async -> RemovalReport {
        var report = RemovalReport()
        var formulas: [CleanItem] = []
        let cleanup = items.filter { $0.removal == .brewCleanup }
        if !cleanup.isEmpty {
            let result = await Homebrew.cleanup()
            if result.succeeded {
                report.freed += cleanup.reduce(0) { $0 + $1.size }
                report.removed += cleanup.map(\.path)
            } else {
                report.failures.append(("brew cleanup", result.error.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        for (removal, run) in [(CleanItem.Removal.macportsReclaim, MacPorts.reclaim), (.nixGarbage, Nix.collectGarbage)] {
            let batch = items.filter { $0.removal == removal }
            guard !batch.isEmpty else { continue }
            let result = await run()
            if result.succeeded {
                report.freed += batch.reduce(0) { $0 + $1.size }
                report.removed += batch.map(\.path)
            } else {
                report.failures.append((batch[0].name, result.error.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        for item in items where !item.removal.isBatch {
            switch item.removal {
            case .trash:
                if case .refused(let reason) = SafetyGuard.check(item.path) {
                    report.failures.append((item.path, "Protected by Lintless: \(reason)"))
                    continue
                }
                do {
                    try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
                    report.freed += item.size
                    report.removed.append(item.path)
                } catch {
                    if !FileScanner.exists(item.path) {
                        report.removed.append(item.path)
                    } else {
                        report.failures.append((item.path, error.localizedDescription))
                    }
                }
            case .brewCleanup, .macportsReclaim, .nixGarbage:
                break
            case .brewUninstall:
                formulas.append(item)
            case .simulator(let udid):
                let result = await Shell.run("/usr/bin/xcrun", ["simctl", "delete", udid])
                if result.succeeded { report.freed += item.size; report.removed.append(item.path) }
                else { report.failures.append((item.name, result.error.trimmingCharacters(in: .whitespacesAndNewlines))) }
            }
        }
        if !formulas.isEmpty {
            let names = formulas.compactMap { if case .brewUninstall(let name) = $0.removal { name } else { nil } }
            let result = await Homebrew.uninstall(names)
            if result.succeeded {
                report.freed += formulas.reduce(0) { $0 + $1.size }
                report.removed += formulas.map(\.path)
            } else {
                report.failures.append((names.joined(separator: ", "), result.error.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        return report
    }
}
