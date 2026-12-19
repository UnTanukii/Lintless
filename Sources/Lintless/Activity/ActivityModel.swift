import Foundation
import LintlessCore
import Observation

nonisolated struct UsageRow: Identifiable, Sendable {
    let id: String
    let name: String
    let appPath: String?
    let counters: ProcessCounters
}

@Observable
final class ActivityModel {
    nonisolated enum Period: String, CaseIterable, Identifiable, Sendable {
        case now, hour, today, week
        var id: String { rawValue }

        var title: String {
            switch self {
            case .now: String(localized: "Now")
            case .hour: String(localized: "Last Hour")
            case .today: String(localized: "Today")
            case .week: String(localized: "7 Days")
            }
        }

        var start: Date {
            switch self {
            case .now: Date()
            case .hour: Date().addingTimeInterval(-3600)
            case .today: Calendar.current.startOfDay(for: Date())
            case .week: Date().addingTimeInterval(-7 * 86_400)
            }
        }
    }

    var period: Period = .now
    private(set) var rows: [UsageRow] = []
    private(set) var interval: TimeInterval = 2
    private(set) var hourly: [(hour: Date, counters: ProcessCounters)] = []
    private(set) var historyStart: Date?
    private var previous: [ProcessSample] = []
    private var previousDate: Date?
    private var live: Task<Void, Never>?

    var historyEnabled: Bool { UserDefaults.standard.bool(forKey: SharedSettings.historyEnabled) }

    func start() {
        stop()
        if period == .now {
            live = Task {
                while !Task.isCancelled {
                    await sampleNow()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
        } else {
            loadHistory()
        }
    }

    func stop() {
        live?.cancel()
        live = nil
        previous = []
        previousDate = nil
    }

    private func sampleNow() async {
        let samples = await Task.detached(priority: .utility) { ProcessSampler.sample() }.value
        let now = Date()
        if let previousDate {
            let map = Dictionary(previous.map { ($0.id, $0.counters) }, uniquingKeysWith: { a, _ in a })
            let deltas = UsageHistory.deltas(samples: samples, previous: map, previousDate: previousDate)
            let names = Dictionary(samples.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
            interval = now.timeIntervalSince(previousDate)
            rows = deltas.map { key, counters in
                UsageRow(id: key, name: names[key]?.name ?? key, appPath: names[key]?.appPath, counters: counters)
            }
        }
        previous = samples
        previousDate = now
    }

    func loadHistory() {
        Task {
            let start = period.start
            let history = await Task.detached(priority: .utility) { UsageHistory.load() }.value
            historyStart = history.hours.keys.compactMap(Int.init).min().map { Date(timeIntervalSince1970: TimeInterval($0) * 3600) }
            rows = history.totals(since: start).map { key, counters in
                let identity = history.apps[key]
                return UsageRow(id: key, name: identity?.name ?? (key as NSString).lastPathComponent, appPath: identity?.appPath, counters: counters)
            }
            hourly = history.hourly(since: period == .hour ? Date().addingTimeInterval(-3600 * 12) : start)
        }
    }
}
