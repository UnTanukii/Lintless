import Foundation
import LintlessCore
import Observation

nonisolated enum SidebarItem: String, CaseIterable, Identifiable, Hashable, Sendable {
    case overview, junk, developer, largeFiles, duplicates
    case uninstaller, updates, loginItems
    case battery, energy, memory, network, security
    case diskMap

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: String(localized: "Overview")
        case .junk: String(localized: "System Junk")
        case .developer: String(localized: "Developer")
        case .largeFiles: String(localized: "Large Files")
        case .duplicates: String(localized: "Duplicates")
        case .uninstaller: String(localized: "Applications")
        case .updates: String(localized: "Updates")
        case .loginItems: String(localized: "Login Items")
        case .battery: String(localized: "Battery")
        case .energy: String(localized: "Energy")
        case .network: String(localized: "Network")
        case .memory: String(localized: "Memory")
        case .security: String(localized: "Suspicious Activity")
        case .diskMap: String(localized: "Disk Map")
        }
    }

    var symbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.33percent"
        case .junk: "trash"
        case .developer: "hammer"
        case .largeFiles: "doc.text.magnifyingglass"
        case .duplicates: "plus.square.on.square"
        case .uninstaller: "square.grid.2x2"
        case .updates: "arrow.down.app"
        case .loginItems: "power"
        case .battery: "battery.75percent"
        case .energy: "bolt"
        case .network: "network"
        case .memory: "memorychip"
        case .security: "exclamationmark.shield"
        case .diskMap: "square.split.2x2"
        }
    }

    enum Group: CaseIterable {
        case clean, apps, activity, storage

        var title: String {
            switch self {
            case .clean: String(localized: "Clean")
            case .apps: String(localized: "Apps")
            case .activity: String(localized: "Activity")
            case .storage: String(localized: "Storage")
            }
        }

        var items: [SidebarItem] {
            switch self {
            case .clean: [.junk, .developer, .largeFiles, .duplicates]
            case .apps: [.uninstaller, .updates, .loginItems]
            case .activity: [.battery, .energy, .memory, .network, .security]
            case .storage: [.diskMap]
            }
        }
    }
}

@Observable
final class AppModel {
    static let shared = AppModel()

    var section: SidebarItem? = .overview
    var showingSetup = false
    var showingTip = false
    var seenTips = Hints.dismissed
    var lintlessUpdate: LintlessRelease?
    var showingUpdateAlert = false

    func checkForLintlessUpdate(userInitiated: Bool = false) {
        let store = UserDefaults.standard
        if !userInitiated {
            guard store.bool(forKey: AppSettings.checkSelfUpdateKey) else { return }
            if let last = store.object(forKey: AppSettings.lastSelfUpdateCheckKey) as? Date, Date().timeIntervalSince(last) < 86_400 { return }
        }
        Task {
            let release = await SelfUpdate.newer(than: AppSettings.appVersion)
            store.set(Date(), forKey: AppSettings.lastSelfUpdateCheckKey)
            lintlessUpdate = release
            if release != nil || userInitiated { showingUpdateAlert = true }
        }
    }
    var disabledSections: Set<SidebarItem> = Set((UserDefaults.standard.stringArray(forKey: AppSettings.disabledSectionsKey) ?? []).compactMap(SidebarItem.init(rawValue:))) {
        didSet {
            UserDefaults.standard.set(disabledSections.map(\.rawValue), forKey: AppSettings.disabledSectionsKey)
            if let section, disabledSections.contains(section) { self.section = .overview }
        }
    }

    func isEnabled(_ item: SidebarItem) -> Bool { item == .overview || !disabledSections.contains(item) }

    func setEnabled(_ enabled: Bool, _ item: SidebarItem) {
        if enabled { disabledSections.remove(item) } else { disabledSections.insert(item) }
    }
    var quickLookURL: URL?

    let junk = CleanModel(symbol: "trash", cacheName: "junk") { await JunkScanner.systemJunk($0) }
    let developer = CleanModel(symbol: "hammer", cacheName: "developer") { await JunkScanner.developerJunk($0) }
    let largeFiles = CleanModel(symbol: "doc.text.magnifyingglass", cacheName: "large-files") { options in
        let items = await FileFinder.largeFiles(roots: FileFinder.defaultRoots, minimumSize: AppSettings.largeFileMinimum, options: options)
        return items.isEmpty ? [] : [CleanGroup(kind: .largeFiles, items: items)]
    }
    let duplicates = CleanModel(symbol: "plus.square.on.square", cacheName: "duplicates") { options in
        await FileFinder.duplicates(roots: FileFinder.defaultRoots, minimumSize: AppSettings.duplicateMinimum, options: options).map {
            CleanGroup(kind: .duplicates, id: $0.id, title: $0.files.first?.name, items: $0.files, sorted: false)
        }
    }
    init() { duplicates.autoSelect = false }

    let uninstaller = UninstallerModel()
    let updates = UpdatesModel()
    let loginItems = LoginItemsModel()
    let activity = ActivityModel()
    let diskMap = DiskMapModel()
    let security = SecurityModel()
    let memory = MemoryModel()

    var cleanModel: CleanModel? {
        switch section {
        case .junk: junk
        case .developer: developer
        case .largeFiles: largeFiles
        case .duplicates: duplicates
        case .uninstaller: uninstaller.mode == .leftovers ? uninstaller.leftovers : nil
        default: nil
        }
    }

    var canRescan: Bool {
        switch section {
        case .overview, .battery, .energy, .network, .memory, nil: false
        default: true
        }
    }

    var canRemove: Bool { cleanModel.map { !$0.selection.isEmpty && $0.phase == .ready } ?? false }

    func rescanCurrent() {
        switch section {
        case .updates: updates.check()
        case .loginItems: loginItems.load()
        case .diskMap: diskMap.scan()
        case .uninstaller: uninstaller.load()
        case .security: security.scan()
        default: cleanModel?.scan()
        }
    }

    func requestRemovalForCurrent() { cleanModel?.confirmingRemoval = true }

    func scanEverything() {
        junk.scan()
        developer.scan()
    }

    func excludeFromScans(_ path: String) {
        AppSettings.addExcludedPath(path)
        for model in [junk, developer, largeFiles, duplicates, uninstaller.leftovers] { model.drop(path: path) }
    }
}
