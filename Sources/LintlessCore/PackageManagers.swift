import Foundation

public enum PackageManager: String, CaseIterable, Sendable, Codable {
    case homebrew, macports, nix, npm, pnpm, pipx, cargo

    public var name: String {
        switch self {
        case .homebrew: "Homebrew"
        case .macports: "MacPorts"
        case .nix: "Nix"
        case .npm: "npm"
        case .pnpm: "pnpm"
        case .pipx: "pipx"
        case .cargo: "Cargo"
        }
    }

    var tool: String {
        switch self {
        case .homebrew: "brew"
        case .macports: "port"
        case .nix: "nix-env"
        case .npm: "npm"
        case .pnpm: "pnpm"
        case .pipx: "pipx"
        case .cargo: "cargo"
        }
    }

    public var executable: String? { Shell.find(tool) }
    public var isInstalled: Bool { executable != nil }
    public var installsSystemWide: Bool { self == .homebrew || self == .macports || self == .nix }
    public var needsAdministrator: Bool { self == .macports }

    public static var installed: [PackageManager] { allCases.filter(\.isInstalled) }
}

public struct PackageUpdate: Hashable, Sendable, Codable {
    public let manager: PackageManager
    public let name: String
    public let installed: String
    public let latest: String
}

public enum PackageUpdates {
    public static func outdated(_ manager: PackageManager) async -> [PackageUpdate] {
        guard let tool = manager.executable else { return [] }
        switch manager {
        case .homebrew:
            return []
        case .macports:
            return parsePortOutdated((await Shell.run(tool, ["-q", "outdated"])).output)
        case .nix:
            let result = await Shell.run(tool, ["-u", "--dry-run"])
            return parseNixUpgrades(result.output + "\n" + result.error)
        case .npm:
            return parseNodeOutdated(Data((await Shell.run(tool, ["outdated", "-g", "--json"])).output.utf8), manager: .npm)
        case .pnpm:
            return parseNodeOutdated(Data((await Shell.run(tool, ["outdated", "-g", "--format", "json"])).output.utf8), manager: .pnpm)
        case .pipx:
            let installed = parsePipxList(Data((await Shell.run(tool, ["list", "--json"])).output.utf8))
            return await installed.concurrentMap(width: 6) { name, version in
                guard let latest = await latestVersion(url: "https://pypi.org/pypi/\(name)/json", path: ["info", "version"]),
                      Version.isNewer(latest, than: version) else { return nil }
                return PackageUpdate(manager: .pipx, name: name, installed: version, latest: latest)
            }.compactMap { $0 }
        case .cargo:
            let installed = parseCargoList((await Shell.run(tool, ["install", "--list"])).output)
            return await installed.concurrentMap(width: 6) { name, version in
                guard let latest = await latestVersion(url: "https://crates.io/api/v1/crates/\(name)", path: ["crate", "max_stable_version"]),
                      Version.isNewer(latest, than: version) else { return nil }
                return PackageUpdate(manager: .cargo, name: name, installed: version, latest: latest)
            }.compactMap { $0 }
        }
    }

    public static func upgrade(_ update: PackageUpdate) async -> ShellResult {
        guard let tool = update.manager.executable else {
            return ShellResult(status: -1, output: "", error: "\(update.manager.name) is not installed")
        }
        switch update.manager {
        case .homebrew: return ShellResult(status: -1, output: "", error: "Use Homebrew.upgrade")
        case .macports: return await Shell.runAsAdministrator(tool, ["-N", "upgrade", update.name])
        case .nix: return await Shell.run(tool, ["-u", update.name])
        case .npm: return await Shell.run(tool, ["install", "-g", "\(update.name)@latest"])
        case .pnpm: return await Shell.run(tool, ["add", "-g", "\(update.name)@latest"])
        case .pipx: return await Shell.run(tool, ["upgrade", update.name])
        case .cargo: return await Shell.run(tool, ["install", "--locked", update.name])
        }
    }

    static func latestVersion(url: String, path: [String]) async -> String? {
        guard let url = URL(string: url) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("Lintless (https://github.com/UnTanukii/Lintless)", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              var node = try? JSONSerialization.jsonObject(with: data) else { return nil }
        for key in path {
            guard let next = (node as? [String: Any])?[key] else { return nil }
            node = next
        }
        return node as? String
    }

    public static func parsePortOutdated(_ output: String) -> [PackageUpdate] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 4, parts[2] == "<" else { return nil }
            return PackageUpdate(manager: .macports, name: parts[0], installed: parts[1], latest: parts[3])
        }
    }

    public static func parseNixUpgrades(_ output: String) -> [PackageUpdate] {
        output.split(separator: "\n").compactMap { line in
            let quoted = line.split(separator: "'").map(String.init)
            guard line.contains("upgrading"), quoted.count >= 4,
                  let from = splitNixName(quoted[1]), let to = splitNixName(quoted[3]) else { return nil }
            return PackageUpdate(manager: .nix, name: from.name, installed: from.version, latest: to.version)
        }
    }

    static func splitNixName(_ full: String) -> (name: String, version: String)? {
        let parts = full.split(separator: "-", omittingEmptySubsequences: false)
        guard let index = parts.firstIndex(where: { $0.first?.isNumber == true }), index > 0 else { return nil }
        return (parts[..<index].joined(separator: "-"), parts[index...].joined(separator: "-"))
    }

    public static func parseNodeOutdated(_ data: Data, manager: PackageManager) -> [PackageUpdate] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return object.compactMap { name, value in
            guard let entry = value as? [String: Any], let current = entry["current"] as? String,
                  let latest = entry["latest"] as? String, Version.isNewer(latest, than: current) else { return nil }
            return PackageUpdate(manager: manager, name: name, installed: current, latest: latest)
        }.sorted { $0.name < $1.name }
    }

    public static func parsePipxList(_ data: Data) -> [(String, String)] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let venvs = object["venvs"] as? [String: Any] else { return [] }
        return venvs.compactMap { name, value in
            guard let metadata = (value as? [String: Any])?["metadata"] as? [String: Any],
                  let main = metadata["main_package"] as? [String: Any],
                  let version = main["package_version"] as? String else { return nil }
            return ((main["package"] as? String) ?? name, version)
        }.sorted { $0.0 < $1.0 }
    }

    public static func parseCargoList(_ output: String) -> [(String, String)] {
        output.split(separator: "\n").compactMap { line in
            guard !line.hasPrefix(" "), line.hasSuffix(":") else { return nil }
            let parts = line.dropLast().split(separator: " ").map(String.init)
            guard parts.count >= 2, parts[1].hasPrefix("v"), !line.contains("(") else { return nil }
            return (parts[0], String(parts[1].dropFirst()))
        }
    }
}

public enum MacPorts {
    public static let distfiles = "/opt/local/var/macports/distfiles"
    static let software = "/opt/local/var/macports/software"

    public static func inactive() async -> [(name: String, version: String)] {
        guard let tool = PackageManager.macports.executable else { return [] }
        return parseInactive((await Shell.run(tool, ["-q", "installed", "inactive"])).output)
    }

    public static func parseInactive(_ output: String) -> [(name: String, version: String)] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count >= 2, parts[1].hasPrefix("@") else { return nil }
            let version = parts[1].dropFirst().split(separator: "+").first.map(String.init) ?? ""
            return (parts[0], version)
        }
    }

    public static func archiveSize(name: String, version: String) -> Int64 {
        let dir = "\(software)/\(name)"
        return FileScanner.entries(atPath: dir)
            .filter { $0.name.hasPrefix("\(name)-\(version)") }
            .reduce(0) { $0 + FileScanner.allocatedSize(ofPath: "\(dir)/\($1.name)") }
    }

    public static func reclaim() async -> ShellResult {
        guard let tool = PackageManager.macports.executable else { return ShellResult(status: -1, output: "", error: "MacPorts is not installed") }
        return await Shell.runAsAdministrator(tool, ["-N", "reclaim"])
    }
}

public enum Nix {
    public static func deadPaths() async -> [String] {
        guard let store = Shell.find("nix-store") else { return [] }
        return (await Shell.run(store, ["--gc", "--print-dead"])).output
            .split(separator: "\n").map(String.init).filter { $0.hasPrefix("/nix/store/") }
    }

    public static func oldGenerations() async -> Int {
        guard let tool = PackageManager.nix.executable else { return 0 }
        return parseGenerations((await Shell.run(tool, ["--list-generations"])).output)
    }

    public static func parseGenerations(_ output: String) -> Int {
        output.split(separator: "\n").filter { line in
            line.trimmingCharacters(in: .whitespaces).first?.isNumber == true && !line.contains("(current)")
        }.count
    }

    public static func collectGarbage() async -> ShellResult {
        guard let tool = Shell.find("nix-collect-garbage") else { return ShellResult(status: -1, output: "", error: "Nix is not installed") }
        return await Shell.run(tool, ["-d"])
    }
}
