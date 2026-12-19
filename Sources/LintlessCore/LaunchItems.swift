import Foundation

public struct LaunchItem: Identifiable, Hashable, Sendable {
    public enum Scope: String, Sendable { case user, allUsers, system }

    public var id: String { path }
    public let path: String
    public let label: String
    public let program: String
    public let scope: Scope
    public let runsAtLoad: Bool
    public let keepsAlive: Bool
    public var isLoaded: Bool
    public var isDisabled: Bool

    public var isEditable: Bool { scope == .user }
}

public enum LaunchItems {
    static var uid: String { String(getuid()) }

    public static func list() async -> [LaunchItem] {
        let folders: [(String, LaunchItem.Scope)] = [
            ("\(FileScanner.home)/Library/LaunchAgents", .user),
            ("/Library/LaunchAgents", .allUsers),
            ("/Library/LaunchDaemons", .system),
        ]
        async let loadedOutput = Shell.run("/bin/launchctl", ["list"])
        async let disabledOutput = Shell.run("/bin/launchctl", ["print-disabled", "gui/\(uid)"])
        let loaded = parseLoaded((await loadedOutput).output)
        let disabled = parseDisabled((await disabledOutput).output)

        var items: [LaunchItem] = []
        for (folder, scope) in folders {
            for entry in FileScanner.entries(atPath: folder) where entry.name.hasSuffix(".plist") {
                let path = "\(folder)/\(entry.name)"
                guard let plist = NSDictionary(contentsOfFile: path) as? [String: Any] else { continue }
                let label = (plist["Label"] as? String) ?? (entry.name as NSString).deletingPathExtension
                let program = (plist["Program"] as? String) ?? ((plist["ProgramArguments"] as? [String])?.first) ?? ""
                let keepAlive = (plist["KeepAlive"] as? Bool) ?? (plist["KeepAlive"] is [String: Any])
                items.append(LaunchItem(
                    path: path, label: label, program: program, scope: scope,
                    runsAtLoad: (plist["RunAtLoad"] as? Bool) ?? false, keepsAlive: keepAlive,
                    isLoaded: loaded.contains(label), isDisabled: disabled.contains(label) || (plist["Disabled"] as? Bool) == true
                ))
            }
        }
        return items.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    public static func parseLoaded(_ output: String) -> Set<String> {
        Set(output.split(separator: "\n").dropFirst().compactMap { line in
            line.split(separator: "\t").last.map(String.init)
        })
    }

    public static func parseDisabled(_ output: String) -> Set<String> {
        Set(output.split(separator: "\n").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasSuffix("=> disabled") || trimmed.hasSuffix("=> true"),
                  let first = trimmed.firstIndex(of: "\""), let last = trimmed[trimmed.index(after: first)...].firstIndex(of: "\"") else { return nil }
            return String(trimmed[trimmed.index(after: first)..<last])
        })
    }

    public static func setEnabled(_ enabled: Bool, item: LaunchItem) async -> ShellResult {
        let target = "gui/\(uid)/\(item.label)"
        if enabled {
            let result = await Shell.run("/bin/launchctl", ["enable", target])
            guard result.succeeded else { return result }
            _ = await Shell.run("/bin/launchctl", ["bootstrap", "gui/\(uid)", item.path])
            return result
        }
        let result = await Shell.run("/bin/launchctl", ["disable", target])
        guard result.succeeded else { return result }
        _ = await Shell.run("/bin/launchctl", ["bootout", target])
        return result
    }
}
