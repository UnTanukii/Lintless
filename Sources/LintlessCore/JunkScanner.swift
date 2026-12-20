import Foundation

public struct ScanOptions: Sendable {
    public var excludedPaths: [String]
    public var downloadsAgeDays: Int
    public var projectRoots: [String]
    public var projectInactivityDays: Int

    public init(excludedPaths: [String] = [], downloadsAgeDays: Int = 90, projectRoots: [String] = [], projectInactivityDays: Int = 90) {
        self.excludedPaths = excludedPaths
        self.downloadsAgeDays = downloadsAgeDays
        self.projectRoots = projectRoots
        self.projectInactivityDays = projectInactivityDays
    }

    public func isExcluded(_ path: String) -> Bool {
        excludedPaths.contains { path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
    }
}

public enum JunkScanner {
    static var home: String { FileScanner.home }

    static let neverTouchCaches: Set<String> = [
        "CloudKit", "com.apple.bird", "com.apple.CloudKit", "FamilyCircle", "com.apple.HomeKit",
        "com.apple.containermanagerd", "com.apple.akd", "com.lintless.app",
    ]

    struct ToolCache {
        let path: String
        let tool: String
        var recommended = true
        var kind: Kind = .downloads

        enum Kind { case downloads, models, browsers, sdk }
    }

    static var toolCaches: [ToolCache] {
        let h = home
        let caches = "\(h)/Library/Caches"
        return [
            ToolCache(path: "\(h)/.npm/_cacache", tool: "npm"),
            ToolCache(path: "\(h)/.npm/_npx", tool: "npx"),
            ToolCache(path: "\(h)/.npm/_logs", tool: "npm logs"),
            ToolCache(path: "\(caches)/pnpm", tool: "pnpm"),
            ToolCache(path: "\(h)/Library/pnpm/store", tool: "pnpm store"),
            ToolCache(path: "\(h)/.local/share/pnpm/store", tool: "pnpm store"),
            ToolCache(path: "\(h)/.pnpm-store", tool: "pnpm store"),
            ToolCache(path: "\(h)/.bun/install/cache", tool: "Bun"),
            ToolCache(path: "\(caches)/Yarn", tool: "Yarn"),
            ToolCache(path: "\(h)/.yarn/berry/cache", tool: "Yarn Berry"),
            ToolCache(path: "\(caches)/node-gyp", tool: "node-gyp", kind: .sdk),
            ToolCache(path: "\(caches)/typescript", tool: "TypeScript"),
            ToolCache(path: "\(caches)/deno", tool: "Deno"),
            ToolCache(path: "\(caches)/electron", tool: "Electron", kind: .sdk),
            ToolCache(path: "\(caches)/electron-builder", tool: "electron-builder", kind: .sdk),
            ToolCache(path: "\(caches)/ms-playwright", tool: "Playwright", kind: .browsers),
            ToolCache(path: "\(h)/.cache/puppeteer", tool: "Puppeteer", kind: .browsers),
            ToolCache(path: "\(h)/.cache/pkg", tool: "pkg"),
            ToolCache(path: "\(caches)/pip", tool: "pip"),
            ToolCache(path: "\(caches)/pypoetry", tool: "Poetry"),
            ToolCache(path: "\(h)/.cache/uv", tool: "uv"),
            ToolCache(path: "\(caches)/uv", tool: "uv"),
            ToolCache(path: "\(caches)/CocoaPods", tool: "CocoaPods"),
            ToolCache(path: "\(caches)/org.carthage.CarthageKit", tool: "Carthage"),
            ToolCache(path: "\(caches)/org.swift.swiftpm", tool: "Swift Package Manager"),
            ToolCache(path: "\(h)/.cargo/registry/cache", tool: "Cargo"),
            ToolCache(path: "\(h)/.cargo/git/db", tool: "Cargo git"),
            ToolCache(path: "\(h)/.gradle/caches", tool: "Gradle"),
            ToolCache(path: "\(h)/.gradle/wrapper/dists", tool: "Gradle wrapper", kind: .sdk),
            ToolCache(path: "\(h)/.m2/repository", tool: "Maven"),
            ToolCache(path: "\(caches)/go-build", tool: "Go build"),
            ToolCache(path: "\(h)/go/pkg/mod", tool: "Go modules", recommended: false),
            ToolCache(path: "\(caches)/composer", tool: "Composer"),
            ToolCache(path: "\(h)/.composer/cache", tool: "Composer"),
            ToolCache(path: "\(h)/.pub-cache", tool: "Dart pub", recommended: false),
            ToolCache(path: "\(h)/.android/cache", tool: "Android SDK", kind: .sdk),
            ToolCache(path: "\(h)/.cache/huggingface", tool: "Hugging Face", recommended: false, kind: .models),
        ]
    }

    public static var packageCachePaths: [String] { toolCaches.map(\.path) }

    static var claimedCacheNames: Set<String> {
        let caches = "\(home)/Library/Caches/"
        var names = Set(packageCachePaths.filter { $0.hasPrefix(caches) }.map { String($0.dropFirst(caches.count).split(separator: "/")[0]) })
        names.insert("Homebrew")
        return names
    }

    public static func systemJunk(_ options: ScanOptions) async -> [CleanGroup] {
        async let caches = children(of: "\(home)/Library/Caches", options: options) { name in
            guard !neverTouchCaches.contains(name), !claimedCacheNames.contains(name) else { return nil }
            return !name.hasPrefix("com.apple.")
        }
        async let logs = children(of: "\(home)/Library/Logs", options: options) { name in
            name == "DiagnosticReports" ? nil : true
        }
        async let crashes = children(of: "\(home)/Library/Logs/DiagnosticReports", options: options) { _ in true }
        async let states = children(of: "\(home)/Library/Saved Application State", options: options) { _ in true }
        async let mail = children(of: "\(home)/Library/Containers/com.apple.mail/Data/Library/Mail Downloads", options: options) { _ in true }
        async let downloads = oldDownloads(options)

        return [
            CleanGroup(kind: .userCaches, items: await caches),
            CleanGroup(kind: .logs, items: await logs),
            CleanGroup(kind: .crashReports, items: await crashes),
            CleanGroup(kind: .savedStates, items: await states),
            CleanGroup(kind: .mailDownloads, items: await mail),
            CleanGroup(kind: .oldDownloads, items: await downloads),
        ].filter { !$0.items.isEmpty }
    }

    public static func developerJunk(_ options: ScanOptions) async -> [CleanGroup] {
        let xcode = "\(home)/Library/Developer/Xcode"
        async let projects = DevArtifacts.scan(options)
        async let packages = toolCacheItems(options)
        async let nodeVersions = nodeVersionItems(options)
        async let derived = children(of: "\(xcode)/DerivedData", options: options) { _ in true }.map { item in
            let project = item.name.split(separator: "-").dropLast().joined(separator: "-")
            return project.isEmpty ? item : item.with(note: String(localized: "Build data of \(project)"))
        }
        async let deviceSupport = deviceSupportItems(options)
        async let archives = children(of: "\(xcode)/Archives", options: options) { _ in false }
        async let simulators = unavailableSimulators()
        async let brew = homebrewItems()
        async let ports = macportsItems()
        async let nix = nixItems()

        return [
            CleanGroup(kind: .inactiveProjects, items: await projects),
            CleanGroup(kind: .packageCaches, items: await packages + nodeVersions),
            CleanGroup(kind: .xcodeDerivedData, items: await derived),
            CleanGroup(kind: .xcodeDeviceSupport, items: await deviceSupport),
            CleanGroup(kind: .simulators, items: await simulators),
            CleanGroup(kind: .xcodeArchives, items: await archives),
            CleanGroup(kind: .homebrewCleanup, items: (await brew).cleanup),
            CleanGroup(kind: .homebrewOrphans, items: (await brew).orphans),
            CleanGroup(kind: .macportsCleanup, items: await ports),
            CleanGroup(kind: .nixGarbage, items: await nix),
        ].filter { !$0.items.isEmpty }
    }

    static func children(of dir: String, options: ScanOptions, include: @Sendable (String) -> Bool?) async -> [CleanItem] {
        let entries = FileScanner.entries(atPath: dir).filter { $0.name != ".DS_Store" && $0.kind != .symlink }
        let candidates: [(String, DirEntry, Bool)] = entries.compactMap { entry in
            let path = "\(dir)/\(entry.name)"
            guard !options.isExcluded(path), let recommended = include(entry.name) else { return nil }
            return (path, entry, recommended)
        }
        let items = await candidates.concurrentMap { path, entry, recommended in
            let size = entry.kind == .directory ? FileScanner.allocatedSize(ofPath: path) : entry.allocatedSize
            return CleanItem(path: path, size: size, modified: entry.modified, recommended: recommended)
        }
        return items.filter { $0.size > 0 }
    }

    static func toolCacheItems(_ options: ScanOptions) async -> [CleanItem] {
        var seen = Set<String>()
        let existing = toolCaches.filter { FileScanner.exists($0.path) && !options.isExcluded($0.path) && seen.insert($0.path).inserted }
        let items = await existing.concurrentMap { cache in
            CleanItem(path: cache.path, name: cache.tool, size: FileScanner.allocatedSize(ofPath: cache.path),
                      modified: FileScanner.modificationDate(ofPath: cache.path), recommended: cache.recommended, note: note(for: cache))
        }
        return items.filter { $0.size > 0 }
    }

    static func note(for cache: ToolCache) -> String {
        switch cache.kind {
        case .downloads:
            cache.recommended
                ? String(localized: "Packages downloaded by \(cache.tool). It downloads them again when a project needs them.")
                : String(localized: "Packages kept by \(cache.tool). Builds may need the network to fetch them again.")
        case .models: String(localized: "Models downloaded by \(cache.tool). They can be very large to download again.")
        case .browsers: String(localized: "Browsers downloaded by \(cache.tool) for tests. Reinstalled on the next install command.")
        case .sdk: String(localized: "Headers and tools downloaded by \(cache.tool). Fetched again on the next build.")
        }
    }

    static func nodeVersionItems(_ options: ScanOptions) async -> [CleanItem] {
        let managers: [(String, String)] = [
            ("\(home)/.nvm/versions/node", "nvm"),
            ("\(home)/.local/share/fnm/node-versions", "fnm"),
            ("\(home)/Library/Application Support/fnm/node-versions", "fnm"),
            ("\(home)/.volta/tools/image/node", "Volta"),
        ]
        let defaultVersion = (try? String(contentsOfFile: "\(home)/.nvm/alias/default", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        var items: [CleanItem] = []
        for (folder, manager) in managers {
            let versions = await children(of: folder, options: options) { _ in false }
            let newest = versions.max { Version.compare($0.name, $1.name) == .orderedAscending }
            items += versions.filter { $0.id != newest?.id && !($0.name.contains(defaultVersion ?? "\u{0}")) }.map {
                CleanItem(path: $0.path, name: "Node.js \($0.name.trimmingCharacters(in: CharacterSet(charactersIn: "v")))", size: $0.size, modified: $0.modified,
                          recommended: false, note: String(localized: "Older Node.js version installed with \(manager). Your newest and default versions are not listed."))
            }
        }
        return items
    }

    static func oldDownloads(_ options: ScanOptions) async -> [CleanItem] {
        let dir = "\(home)/Downloads"
        let cutoff = Date().addingTimeInterval(-Double(options.downloadsAgeDays) * 86_400)
        return await children(of: dir, options: options) { _ in false }
            .filter { ($0.modified ?? .distantFuture) < cutoff }
    }

    static func deviceSupportItems(_ options: ScanOptions) async -> [CleanItem] {
        let base = "\(home)/Library/Developer/Xcode"
        var items: [CleanItem] = []
        for platform in ["iOS DeviceSupport", "watchOS DeviceSupport", "tvOS DeviceSupport", "visionOS DeviceSupport"] {
            let all = await children(of: "\(base)/\(platform)", options: options) { _ in true }
            let newest = all.max { ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) }
            items += all.map {
                CleanItem(path: $0.path, name: "\(platform.replacingOccurrences(of: " DeviceSupport", with: "")) \($0.name)", size: $0.size, modified: $0.modified, recommended: $0.id != newest?.id)
            }
        }
        return items
    }

    static func unavailableSimulators() async -> [CleanItem] {
        guard FileScanner.exists("\(home)/Library/Developer/CoreSimulator/Devices") else { return [] }
        let result = await Shell.run("/usr/bin/xcrun", ["simctl", "list", "devices", "unavailable", "-j"])
        struct Device: Decodable { let udid: String; let name: String; let dataPath: String? }
        struct Payload: Decodable { let devices: [String: [Device]] }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: Data(result.output.utf8)) else { return [] }
        let devices = payload.devices.values.flatMap { $0 }
        return await devices.concurrentMap { device in
            let path = "\(home)/Library/Developer/CoreSimulator/Devices/\(device.udid)"
            return CleanItem(path: path, name: device.name, size: FileScanner.allocatedSize(ofPath: path), removal: .simulator(udid: device.udid),
                             note: String(localized: "The runtime for this simulator is no longer installed, so it can't start."))
        }
    }

    static func brewEntryName(_ path: String) -> String {
        let last = (path as NSString).lastPathComponent
        if path.contains("/Cellar/") {
            let formula = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent
            return "\(formula) \(last)"
        }
        return last.replacingOccurrences(of: "_bottle_manifest--", with: " manifest ").replacingOccurrences(of: "--", with: " ")
    }

    static func brewEntryNote(_ path: String) -> String {
        if path.contains("/Cellar/") || path.contains("/Caskroom/") {
            return String(localized: "Older version kept after an upgrade. The current version stays installed.")
        }
        if path.contains("_bottle_manifest--") || path.hasSuffix(".json") {
            return String(localized: "Download details Homebrew saved for an install that is already done.")
        }
        if path.contains("/vendor/portable-ruby/") {
            return String(localized: "Older copy of the Ruby that Homebrew runs on.")
        }
        if path.contains("/Logs/") || path.hasSuffix(".log") {
            return String(localized: "Install log.")
        }
        return String(localized: "Installer already used. Homebrew downloads it again if you reinstall.")
    }

    static func macportsItems() async -> [CleanItem] {
        guard PackageManager.macports.isInstalled else { return [] }
        var items = await MacPorts.inactive().map { port in
            CleanItem(path: "macports://\(port.name)@\(port.version)", name: "\(port.name) \(port.version)",
                      size: MacPorts.archiveSize(name: port.name, version: port.version), removal: .macportsReclaim,
                      recommended: true, note: String(localized: "Inactive version. A newer one is installed and active."))
        }
        let distfiles = FileScanner.allocatedSize(ofPath: MacPorts.distfiles)
        if distfiles > 0 {
            items.append(CleanItem(path: MacPorts.distfiles, name: String(localized: "Source downloads"), size: distfiles, removal: .macportsReclaim,
                                   recommended: true, note: String(localized: "Archives MacPorts downloaded to build ports. Fetched again if a port needs them.")))
        }
        return items
    }

    static func nixItems() async -> [CleanItem] {
        guard PackageManager.nix.isInstalled else { return [] }
        async let generations = Nix.oldGenerations()
        let dead = await Nix.deadPaths()
        let size = await dead.concurrentMap(width: 8) { FileScanner.allocatedSize(ofPath: $0) }.reduce(0, +)
        let old = await generations
        guard size > 0 || old > 0 else { return [] }
        return [CleanItem(path: "nix://garbage", name: String(localized: "Unused store paths"), size: size, removal: .nixGarbage, recommended: true,
                          note: String(localized: "\(dead.count) store paths and \(old) old profile versions. Runs nix-collect-garbage -d, so you can no longer roll back to those versions."))]
    }

    static func homebrewItems() async -> (cleanup: [CleanItem], orphans: [CleanItem]) {
        guard Homebrew.isInstalled else { return ([], []) }
        async let preview = Homebrew.cleanupPreview()
        async let orphanNames = Homebrew.orphans()
        let cleanup = await preview.map { entry in
            CleanItem(path: entry.path, name: brewEntryName(entry.path), size: entry.size, modified: FileScanner.modificationDate(ofPath: entry.path),
                      removal: .brewCleanup, note: brewEntryNote(entry.path))
        }
        let orphans = await (await orphanNames).concurrentMap { name in
            let cellar = Homebrew.cellarPath(of: name)
            return CleanItem(path: cellar ?? "brew://\(name)", name: name, size: cellar.map(FileScanner.allocatedSize(ofPath:)) ?? 0, removal: .brewUninstall(formula: name),
                             recommended: false, note: String(localized: "Installed as a dependency. No formula you installed needs it now."))
        }
        return (cleanup, orphans)
    }
}
