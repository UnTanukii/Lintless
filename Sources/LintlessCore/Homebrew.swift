import Foundation

public struct OutdatedPackage: Identifiable, Hashable, Sendable, Codable {
    public var id: String { (isCask ? "cask:" : "formula:") + name }
    public let name: String
    public let installed: String
    public let latest: String
    public let isCask: Bool
    public let pinned: Bool
}

public enum Homebrew {
    public static var executable: String? { Shell.find("brew") }
    public static var isInstalled: Bool { executable != nil }

    private static let quiet = ["HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ENV_HINTS": "1", "HOMEBREW_NO_ANALYTICS": "1"]

    static func brew(_ arguments: [String]) async -> ShellResult {
        guard let executable else { return ShellResult(status: -1, output: "", error: "Homebrew is not installed") }
        return await Shell.run(executable, arguments, environment: quiet)
    }

    public static func update() async -> ShellResult { await brew(["update", "--quiet"]) }

    public static func outdated() async -> [OutdatedPackage] {
        let result = await brew(["outdated", "--json=v2"])
        return parseOutdated(Data(result.output.utf8))
    }

    public static func parseOutdated(_ data: Data) -> [OutdatedPackage] {
        struct Entry: Decodable {
            let name: String
            let installed_versions: [String]
            let current_version: String
            let pinned: Bool?
        }
        struct Payload: Decodable {
            let formulae: [Entry]
            let casks: [Entry]
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return [] }
        let formulae = payload.formulae.map {
            OutdatedPackage(name: $0.name, installed: $0.installed_versions.last ?? "", latest: $0.current_version, isCask: false, pinned: $0.pinned ?? false)
        }
        let casks = payload.casks.map {
            OutdatedPackage(name: $0.name, installed: $0.installed_versions.last ?? "", latest: $0.current_version, isCask: true, pinned: $0.pinned ?? false)
        }
        return (formulae + casks).sorted { $0.name < $1.name }
    }

    public static func upgrade(_ package: OutdatedPackage) async -> ShellResult {
        await brew(package.isCask ? ["upgrade", "--cask", package.name] : ["upgrade", "--formula", package.name])
    }

    public static func orphans() async -> [String] {
        parseAutoremove((await brew(["autoremove", "--dry-run"])).output)
    }

    public static func parseAutoremove(_ output: String) -> [String] {
        output.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("==>") && !$0.contains(" ") }
    }

    public static func cleanupPreview() async -> [(path: String, size: Int64)] {
        parseCleanupLines((await brew(["cleanup", "-s", "--prune=all", "--dry-run"])).output)
    }

    public static func parseCleanupLines(_ output: String) -> [(path: String, size: Int64)] {
        output.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("Would remove: ") else { return nil }
            var rest = line.dropFirst("Would remove: ".count)
            var size: Int64 = 0
            if rest.hasSuffix(")"), let open = rest.lastIndex(of: "(") {
                let inside = rest[rest.index(after: open)..<rest.index(before: rest.endIndex)]
                size = parseSize(String(inside.split(separator: ",").last ?? "").trimmingCharacters(in: .whitespaces))
                rest = rest[..<open]
            }
            return (rest.trimmingCharacters(in: .whitespaces), size)
        }
    }

    public static func parseCleanupSize(_ output: String) -> Int64 {
        guard let range = output.range(of: "free approximately ") else { return 0 }
        let rest = output[range.upperBound...].prefix { !$0.isWhitespace }
        return parseSize(String(rest.trimmingCharacters(in: CharacterSet(charactersIn: "."))))
    }

    public static func parseSize(_ text: String) -> Int64 {
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("KB", 1e3), ("B", 1)]
        for (suffix, factor) in units where text.hasSuffix(suffix) {
            let number = text.dropLast(suffix.count).replacingOccurrences(of: ",", with: "")
            return Int64((Double(number) ?? 0) * factor)
        }
        return 0
    }

    public static func installedCaskApps() async -> [String: String] {
        parseCaskApps(Data((await brew(["info", "--cask", "--json=v2", "--installed"])).output.utf8))
    }

    public static func parseCaskApps(_ data: Data) -> [String: String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = json["casks"] as? [[String: Any]] else { return [:] }
        var apps: [String: String] = [:]
        for cask in casks {
            guard let token = cask["token"] as? String, let artifacts = cask["artifacts"] as? [Any] else { continue }
            for case let artifact as [String: Any] in artifacts {
                for case let name as String in (artifact["app"] as? [Any]) ?? [] {
                    apps[(name as NSString).lastPathComponent] = token
                }
            }
        }
        return apps
    }

    public static func install(_ formula: String) async -> ShellResult { await brew(["install", "--formula", formula]) }

    public static func cleanup() async -> ShellResult { await brew(["cleanup", "-s", "--prune=all"]) }

    public static func uninstall(_ formulas: [String]) async -> ShellResult {
        await brew(["uninstall", "--formula"] + formulas)
    }

    public static func cellarPath(of formula: String) -> String? {
        ["/opt/homebrew/Cellar", "/usr/local/Cellar"].map { "\($0)/\(formula)" }.first(where: FileScanner.exists)
    }
}

public enum MacAppStore {
    public struct Update: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let installed: String
        public let latest: String
    }

    public static var mas: String? { Shell.find("mas") }

    public struct StoreRelease: Sendable {
        public let app: InstalledApp
        public let version: String
        public let trackID: Int
    }

    public static func lookupUpdates(_ apps: [InstalledApp], country: String, session: URLSession = .shared) async -> [StoreRelease] {
        let storeApps = apps.filter(\.fromAppStore)
        let results = await storeApps.concurrentMap(width: 6) { app -> StoreRelease? in
            var components = URLComponents(string: "https://itunes.apple.com/lookup")!
            components.queryItems = [URLQueryItem(name: "bundleId", value: app.bundleID), URLQueryItem(name: "country", value: country), URLQueryItem(name: "entity", value: "desktopSoftware")]
            guard let url = components.url,
                  let (data, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let release = parseLookup(data, for: app),
                  Version.isNewer(release.version, than: app.version) else { return nil }
            return release
        }
        return results.compactMap { $0 }
    }

    public static func parseLookup(_ data: Data, for app: InstalledApp) -> StoreRelease? {
        struct Payload: Decodable {
            struct Result: Decodable { let version: String; let trackId: Int; let bundleId: String? }
            let results: [Result]
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data),
              let result = payload.results.first(where: { $0.bundleId == nil || $0.bundleId == app.bundleID }) else { return nil }
        return StoreRelease(app: app, version: result.version, trackID: result.trackId)
    }

    public static func outdated() async -> [Update] {
        guard let mas else { return [] }
        return parseOutdated((await Shell.run(mas, ["outdated"])).output)
    }

    public static func parseOutdated(_ output: String) -> [Update] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.trimmingCharacters(in: .whitespaces)
            guard let space = parts.firstIndex(of: " "),
                  let open = parts.lastIndex(of: "("), let close = parts.lastIndex(of: ")"), open < close else { return nil }
            let id = String(parts[..<space])
            guard Int(id) != nil else { return nil }
            let name = parts[parts.index(after: space)..<open].trimmingCharacters(in: .whitespaces)
            let versions = parts[parts.index(after: open)..<close].components(separatedBy: " -> ")
            guard versions.count == 2 else { return nil }
            return Update(id: id, name: name, installed: versions[0], latest: versions[1])
        }
    }

    public static func upgrade(_ id: String) async -> ShellResult {
        guard let mas else { return ShellResult(status: -1, output: "", error: "mas is not installed") }
        return await Shell.run(mas, ["upgrade", id])
    }
}
