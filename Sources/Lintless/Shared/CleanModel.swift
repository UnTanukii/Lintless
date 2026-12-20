import Foundation
import LintlessCore
import Observation

@Observable
final class CleanModel {
    enum Phase: Equatable { case idle, scanning, ready, removing }

    let symbol: String
    var autoSelect = true
    private let scanner: (ScanOptions) async -> [CleanGroup]

    private(set) var phase: Phase = .idle
    private(set) var groups: [CleanGroup] = [] {
        didSet { itemsByID = Dictionary(groups.flatMap(\.items).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
    }
    private(set) var scannedAt: Date?
    private(set) var scanDuration: TimeInterval = 0
    var selection: Set<String> = []
    var confirmingRemoval = false
    var report: RemovalReport?
    private var task: Task<Void, Never>?

    let cacheName: String?

    init(symbol: String, cacheName: String? = nil, scanner: @escaping (ScanOptions) async -> [CleanGroup]) {
        self.symbol = symbol
        self.cacheName = cacheName
        self.scanner = scanner
        restore()
    }

    private func restore() {
        guard let cacheName else { return }
        Task {
            let cache = await Task.detached(priority: .utility) { ScanCache.load(cacheName) }.value
            guard let cache, phase == .idle else { return }
            groups = cache.groups
            selection = autoSelect ? Set(cache.groups.flatMap(\.items).filter(\.recommended).map(\.id)) : []
            scannedAt = cache.date
            phase = .ready
        }
    }

    private func persist() {
        guard let cacheName, let scannedAt else { return }
        let cache = ScanCache(date: scannedAt, groups: groups)
        Task.detached(priority: .utility) { cache.save(cacheName) }
    }

    var totalSize: Int64 { groups.reduce(0) { $0 + $1.size } }
    var itemCount: Int { groups.reduce(0) { $0 + $1.items.count } }
    private var itemsByID: [String: CleanItem] = [:]
    var selectedItems: [CleanItem] { selection.compactMap { itemsByID[$0] } }
    var selectedSize: Int64 { selection.reduce(0) { $0 + (itemsByID[$1]?.size ?? 0) } }
    var selectionHasPermanentRemoval: Bool { selectedItems.contains { !$0.isReversible } }

    func scan() {
        task?.cancel()
        phase = .scanning
        report = nil
        let started = Date()
        task = Task {
            let found = await scanner(AppSettings.scanOptions)
            guard !Task.isCancelled else { return }
            groups = found
            selection = autoSelect ? Set(found.flatMap(\.items).filter(\.recommended).map(\.id)) : []
            scannedAt = Date()
            scanDuration = Date().timeIntervalSince(started)
            phase = .ready
            persist()
        }
    }

    func scanIfNeeded() {
        if phase == .idle { scan() }
    }

    func cancel() {
        task?.cancel()
        phase = scannedAt == nil ? .idle : .ready
    }

    func isSelected(_ item: CleanItem) -> Bool { selection.contains(item.id) }

    func setSelected(_ selected: Bool, _ item: CleanItem) {
        let linked = item.removal == .brewCleanup ? groups.flatMap(\.items).filter { $0.removal == .brewCleanup }.map(\.id) : [item.id]
        if selected { selection.formUnion(linked) } else { selection.subtract(linked) }
    }

    func selectRecommended() {
        selection = Set(groups.flatMap(\.items).filter(\.recommended).map(\.id))
    }

    func selectNone() { selection.removeAll() }

    func removeSelection() {
        let items = selectedItems
        guard !items.isEmpty else { return }
        phase = .removing
        Task {
            let result = await Remover.remove(items)
            CleanHistory.record(result, source: cacheName ?? "apps")
            let removed = Set(result.removed)
            groups = groups.compactMap { group in
                var group = group
                group.items.removeAll { removed.contains($0.path) }
                return group.items.isEmpty ? nil : group
            }
            selection.subtract(removed)
            report = result
            phase = .ready
            persist()
        }
    }

    func drop(path: String) {
        groups = groups.compactMap { group in
            var group = group
            group.items.removeAll { $0.path == path || $0.path.hasPrefix(path + "/") }
            return group.items.isEmpty ? nil : group
        }
        selection = selection.filter { $0 != path && !$0.hasPrefix(path + "/") }
        persist()
    }

    func replace(with groups: [CleanGroup], selectRecommended: Bool = true) {
        self.groups = groups
        selection = selectRecommended ? Set(groups.flatMap(\.items).filter(\.recommended).map(\.id)) : []
        scannedAt = Date()
        phase = .ready
    }
}
