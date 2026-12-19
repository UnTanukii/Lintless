import Foundation

public struct BackgroundItem: Identifiable, Hashable, Sendable, Codable {
    public enum Kind: String, Sendable, Codable { case app, agent, daemon, other }

    public var id: String { identifier.isEmpty ? name + url : identifier }
    public let name: String
    public let developer: String
    public let kind: Kind
    public let enabled: Bool
    public let allowed: Bool
    public let identifier: String
    public let bundleID: String
    public let url: String
}

public enum BackgroundItems {
    public static func list() async -> [BackgroundItem] {
        parse((await Shell.run("/usr/bin/sfltool", ["dumpbtm"])).output)
    }

    public static func openAtLogin(_ items: [BackgroundItem], home: String = FileScanner.home) -> [BackgroundItem] {
        var seen = Set<String>()
        return items.filter { $0.kind == .app && $0.enabled && $0.allowed }
            .filter { seen.insert($0.bundleID.isEmpty ? $0.name : $0.bundleID).inserted }
            .map { item in
                let uidPrefix = "/Users/\(getuid())/"
                guard item.url.hasPrefix(uidPrefix) else { return item }
                return BackgroundItem(name: item.name, developer: item.developer, kind: item.kind, enabled: item.enabled, allowed: item.allowed,
                                      identifier: item.identifier, bundleID: item.bundleID, url: home + "/" + item.url.dropFirst(uidPrefix.count))
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func parse(_ output: String) -> [BackgroundItem] {
        var items: [BackgroundItem] = []
        var fields: [String: String] = [:]

        func flush() {
            guard let name = fields["Name"], let type = fields["Type"] else { fields = [:]; return }
            let disposition = fields["Disposition"] ?? ""
            let kind: BackgroundItem.Kind = type.hasPrefix("app") ? .app
                : type.contains("daemon") ? .daemon
                : type.contains("agent") ? .agent : .other
            items.append(BackgroundItem(
                name: name, developer: fields["Developer Name"] ?? "", kind: kind,
                enabled: disposition.contains("[enabled"), allowed: !disposition.contains("disallowed"),
                identifier: fields["Identifier"] ?? "", bundleID: fields["Bundle Identifier"] ?? "",
                url: (fields["URL"] ?? "").replacingOccurrences(of: "file://", with: "")
            ))
            fields = [:]
        }

        for raw in output.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#"), line.hasSuffix(":") { flush(); continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if ["Name", "Developer Name", "Type", "Disposition", "Identifier", "Bundle Identifier", "URL"].contains(key), fields[key] == nil {
                fields[key] = value
            }
        }
        flush()
        return items
    }
}
