import Foundation

public struct SystemUpdate: Hashable, Sendable, Codable {
    public let label: String
    public let title: String
    public let version: String
    public let size: Int64
    public let needsRestart: Bool

    public var isMacOS: Bool { title.hasPrefix("macOS") }
}

public enum SystemUpdates {
    public static func available() async -> [SystemUpdate] {
        parse((await Shell.run("/usr/sbin/softwareupdate", ["-l"])).output)
    }

    public static func parse(_ output: String) -> [SystemUpdate] {
        var updates: [SystemUpdate] = []
        var label = ""
        for raw in output.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("* Label:") {
                label = line.dropFirst("* Label:".count).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard line.hasPrefix("Title:") else { continue }
            var fields: [String: String] = [:]
            for part in line.split(separator: ",") {
                let pair = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if pair.count == 2 { fields[pair[0]] = pair[1] }
            }
            guard let title = fields["Title"] else { continue }
            let kib = Int64((fields["Size"] ?? "").filter(\.isNumber)) ?? 0
            updates.append(SystemUpdate(label: label, title: title, version: fields["Version"] ?? "",
                                        size: kib * 1024, needsRestart: fields["Action"] == "restart"))
        }
        return updates
    }
}
