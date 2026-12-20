import Foundation

public struct CleanRecord: Codable, Sendable, Identifiable {
    public var id: Date { date }
    public let date: Date
    public let source: String
    public let freed: Int64
    public let items: Int
}

public enum CleanHistory {
    public static var fileURL: URL {
        URL(fileURLWithPath: FileScanner.home).appendingPathComponent("Library/Application Support/Lintless/cleaned.json")
    }

    public static func load(from url: URL = fileURL) -> [CleanRecord] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([CleanRecord].self, from: data)) ?? []
    }

    public static func record(_ report: RemovalReport, source: String, at url: URL = fileURL, date: Date = Date()) {
        guard !report.removed.isEmpty else { return }
        var records = load(from: url)
        records.append(CleanRecord(date: date, source: source, freed: report.freed, items: report.removed.count))
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(records).write(to: url, options: .atomic)
    }

    public struct Summary: Sendable {
        public var freed: Int64 = 0
        public var items = 0
        public var cleanups = 0
        public var last: Date?
        public var bySource: [String: Int64] = [:]

        public init() {}
    }

    public static func summary(_ records: [CleanRecord]) -> Summary {
        var summary = Summary()
        for record in records {
            summary.freed += record.freed
            summary.items += record.items
            summary.cleanups += 1
            summary.last = max(summary.last ?? record.date, record.date)
            summary.bySource[record.source, default: 0] += record.freed
        }
        return summary
    }
}
