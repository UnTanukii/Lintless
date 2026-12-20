import Foundation

public struct InstalledApp: Identifiable, Hashable, Sendable {
    public var id: String { path }
    public let path: String
    public let name: String
    public let bundleID: String
    public let version: String
    public let build: String
    public let feedURL: URL?
    public let fromAppStore: Bool
    public let isApple: Bool
}

public enum AppInventory {
    public static var searchFolders: [String] {
        ["/Applications", "\(FileScanner.home)/Applications", "/Applications/Utilities"]
    }

    public static func installedApps() async -> [InstalledApp] {
        var seen = Set<String>()
        var apps: [InstalledApp] = []
        for folder in searchFolders {
            for entry in FileScanner.entries(atPath: folder) where entry.name.hasSuffix(".app") {
                let path = "\(folder)/\(entry.name)"
                guard seen.insert(path).inserted, let app = read(path) else { continue }
                apps.append(app)
            }
            for entry in FileScanner.entries(atPath: folder) where entry.kind == .directory && !entry.name.hasSuffix(".app") && folder != "/Applications/Utilities" {
                for inner in FileScanner.entries(atPath: "\(folder)/\(entry.name)") where inner.name.hasSuffix(".app") {
                    let path = "\(folder)/\(entry.name)/\(inner.name)"
                    if seen.insert(path).inserted, let app = read(path) { apps.append(app) }
                }
            }
        }
        for path in await spotlightApps() where seen.insert(path).inserted {
            if let app = read(path) { apps.append(app) }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func spotlightApps(home: String = FileScanner.home) async -> [String] {
        let result = await Shell.run("/usr/bin/mdfind", ["-onlyin", home, "kMDItemContentType == 'com.apple.application-bundle'"])
        return filterSpotlightApps(result.output.split(separator: "\n").map(String.init), home: home)
    }

    static func filterSpotlightApps(_ paths: [String], home: String) -> [String] {
        let skipped = ["/Library/", "/.Trash/", "/DerivedData/", "/node_modules/", "/.build/", "/Pods/", "/.cache/"]
        return paths.filter { path in
            path.hasSuffix(".app") && path.hasPrefix(home + "/")
                && !path.dropLast(4).contains(".app/")
                && !skipped.contains { path.contains($0) }
                && !path.hasPrefix(home + "/Applications/")
        }
    }

    public static func read(_ path: String) -> InstalledApp? {
        guard let info = NSDictionary(contentsOfFile: "\(path)/Contents/Info.plist") as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String else { return nil }
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let feed = (info["SUFeedURL"] as? String).flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }
        return InstalledApp(
            path: path,
            name: name,
            bundleID: bundleID,
            version: (info["CFBundleShortVersionString"] as? String) ?? "",
            build: (info["CFBundleVersion"] as? String) ?? "",
            feedURL: feed.flatMap { $0.scheme == "https" ? $0 : nil },
            fromAppStore: FileScanner.exists("\(path)/Contents/_MASReceipt/receipt"),
            isApple: bundleID.hasPrefix("com.apple.")
        )
    }

    public static func leftovers(for app: InstalledApp) async -> [CleanItem] {
        let lib = "\(FileScanner.home)/Library"
        let id = app.bundleID
        let byName = ["\(lib)/Application Support/\(app.name)", "\(lib)/Caches/\(app.name)", "\(lib)/Logs/\(app.name)"]
        var candidates = [
            "\(lib)/Application Support/\(id)",
            "\(lib)/Caches/\(id)",
            "\(lib)/Preferences/\(id).plist", "\(lib)/Containers/\(id)",
            "\(lib)/Saved Application State/\(id).savedState", "\(lib)/HTTPStorages/\(id)", "\(lib)/HTTPStorages/\(id).binarycookies",
            "\(lib)/WebKit/\(id)", "\(lib)/Logs/\(id)", "\(lib)/Cookies/\(id).binarycookies",
            "\(lib)/Application Scripts/\(id)",
        ]
        for folder in ["Group Containers", "LaunchAgents", "Preferences", "Application Scripts", "Containers", "Caches"] {
            for entry in FileScanner.entries(atPath: "\(lib)/\(folder)") where matches(entry.name, bundleID: id) {
                candidates.append("\(lib)/\(folder)/\(entry.name)")
            }
        }
        let exact = Set(candidates).filter(FileScanner.exists)
        let named = Set(byName).filter(FileScanner.exists).subtracting(exact)
        let entries = exact.sorted().map { ($0, true) } + named.sorted().map { ($0, false) }
        return await entries.concurrentMap { path, sure in
            CleanItem(path: path, size: FileScanner.allocatedSize(ofPath: path), modified: FileScanner.modificationDate(ofPath: path), recommended: sure,
                      note: sure ? nil : String(localized: "Matched by name only. Check that no other app uses it."))
        }.filter { SafetyGuard.isAllowed($0.path) }
    }

    public static func orphanedLeftovers(installed: [InstalledApp], isInstalled: @Sendable (String) -> Bool) async -> [CleanItem] {
        let lib = "\(FileScanner.home)/Library"
        let known = Set(installed.map { $0.bundleID.lowercased() })
        var found: [String] = []
        for folder in ["Application Support", "Caches", "Containers", "Saved Application State", "HTTPStorages", "WebKit", "Preferences"] {
            for entry in FileScanner.entries(atPath: "\(lib)/\(folder)") {
                guard let id = bundleIdentifier(fromFileName: entry.name),
                      !known.contains(id.lowercased()), !isProtected(id), !isInstalled(id) else { continue }
                found.append("\(lib)/\(folder)/\(entry.name)")
            }
        }
        return await found.concurrentMap { path in
            CleanItem(path: path, size: FileScanner.allocatedSize(ofPath: path), modified: FileScanner.modificationDate(ofPath: path), recommended: false)
        }.filter { $0.size > 0 }
    }

    public static func matches(_ name: String, bundleID id: String) -> Bool {
        var base = name
        for suffix in [".savedState", ".binarycookies", ".plist"] where base.hasSuffix(suffix) { base = String(base.dropLast(suffix.count)) }
        return base == id || base.hasPrefix(id + ".") || base.hasSuffix("." + id) || base.contains("." + id + ".")
    }

    public static func bundleIdentifier(fromFileName name: String) -> String? {
        var base = name
        for suffix in [".savedState", ".binarycookies", ".plist"] where base.hasSuffix(suffix) {
            base = String(base.dropLast(suffix.count))
        }
        let parts = base.split(separator: ".")
        guard parts.count >= 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }),
              parts[0].count <= 4, parts[0].allSatisfy(\.isLowercase) else { return nil }
        return base
    }

    static func isProtected(_ id: String) -> Bool {
        let lower = id.lowercased()
        return ["com.apple.", "com.lintless.", "group.com.apple.", "systemgroup."].contains { lower.hasPrefix($0) }
    }
}
