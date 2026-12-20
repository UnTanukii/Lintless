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
    public var parent: String = ""
    public var lastUse: Date?
}

public struct BackgroundApp: Identifiable, Hashable, Sendable {
    public var id: String { bundleID.isEmpty ? name : bundleID }
    public let name: String
    public let bundleID: String
    public let url: String
    public let allowed: Bool
    public let lastUse: Date?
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

    public static func backgroundApps(_ items: [BackgroundItem], home: String = FileScanner.home) -> [BackgroundApp] {
        let children = Dictionary(grouping: items.filter { $0.kind != .app && !$0.parent.isEmpty }, by: \.parent)
        var seen = Set<String>()
        let uidPrefix = "/Users/\(getuid())/"
        return items.filter { $0.kind == .app }
            .compactMap { app -> BackgroundApp? in
                let own = children[app.identifier] ?? []
                guard !own.isEmpty, seen.insert(app.bundleID.isEmpty ? app.name : app.bundleID).inserted else { return nil }
                let url = app.url.hasPrefix(uidPrefix) ? home + "/" + app.url.dropFirst(uidPrefix.count) : app.url
                return BackgroundApp(name: app.name, bundleID: app.bundleID, url: url,
                                     allowed: own.contains { $0.enabled && $0.allowed },
                                     lastUse: own.compactMap(\.lastUse).max())
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static let lastUseFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ssZZZZZ"
        return formatter
    }()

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
                url: (fields["URL"] ?? "").replacingOccurrences(of: "file://", with: "").replacingOccurrences(of: "(null)", with: ""),
                parent: fields["Parent Identifier"] ?? "",
                lastUse: fields["Last Use"].flatMap { lastUseFormat.date(from: $0) }
            ))
            fields = [:]
        }

        for raw in output.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#"), line.hasSuffix(":") { flush(); continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon])
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if ["Name", "Developer Name", "Type", "Disposition", "Identifier", "Bundle Identifier", "URL", "Parent Identifier", "Last Use"].contains(key), fields[key] == nil {
                fields[key] = value
            }
        }
        flush()
        return items
    }
}
