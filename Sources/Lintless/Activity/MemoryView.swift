import AppKit
import LintlessCore
import Observation
import SwiftUI

nonisolated struct MemoryRow: Identifiable, Sendable {
    let id: String
    let name: String
    let appPath: String?
    let memory: Double
    let processes: Int
}

@Observable
final class MemoryModel {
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
    }

    var period: Period = .now {
        didSet { if oldValue != period { Task { await refresh() } } }
    }
    private(set) var stats: MemoryStats?
    private(set) var rows: [MemoryRow] = []
    private(set) var historyRows: [MemoryRow] = []
    var shownRows: [MemoryRow] { period == .now ? rows : historyRows }
    private(set) var bootDate = SystemStats.bootDate()
    private var live: Task<Void, Never>?

    func start() {
        live?.cancel()
        live = Task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    func stop() {
        live?.cancel()
        live = nil
    }

    func refresh() async {
        let (stats, rows) = await Task.detached(priority: .utility) { () -> (MemoryStats?, [MemoryRow]) in
            let samples = ProcessSampler.sample(includeNetwork: false)
            let grouped = Dictionary(grouping: samples, by: \.key)
            let rows = grouped.map { key, group in
                MemoryRow(id: key, name: group[0].name, appPath: group[0].appPath, memory: group.reduce(0) { $0 + $1.memory }, processes: group.count)
            }
            return (SystemStats.memory(), rows.sorted { $0.memory > $1.memory })
        }.value
        self.stats = stats
        self.rows = rows
        bootDate = SystemStats.bootDate()
        if period != .now {
            let start: Date = switch period {
            case .hour: Date().addingTimeInterval(-3600)
            case .today: Calendar.current.startOfDay(for: Date())
            default: Date().addingTimeInterval(-7 * 86_400)
            }
            historyRows = await Task.detached(priority: .utility) { () -> [MemoryRow] in
                let history = UsageHistory.load()
                return history.averageMemory(since: start).map { key, bytes in
                    let identity = history.apps[key]
                    return MemoryRow(id: key, name: identity?.name ?? (key as NSString).lastPathComponent,
                                     appPath: identity?.appPath, memory: bytes, processes: 0)
                }
                .sorted { $0.memory > $1.memory }
            }.value
        }
    }

    func quit(_ row: MemoryRow) {
        guard let path = row.appPath, !path.hasPrefix("/System/") else { return }
        for app in NSWorkspace.shared.runningApplications where app.bundleURL?.path == path { app.terminate() }
    }
}

enum Uptime {
    static func days(since boot: Date?) -> Double {
        guard let boot else { return 0 }
        return Date().timeIntervalSince(boot) / 86_400
    }

    static func text(since boot: Date?) -> String {
        guard let boot else { return String(localized: "Unknown") }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 2
        return formatter.string(from: Date().timeIntervalSince(boot)) ?? ""
    }

    static func advice(since boot: Date?, stats: MemoryStats?) -> BatteryTip? {
        let days = days(since: boot)
        if days >= 14 {
            return BatteryTip(id: "uptime-long", symbol: "arrow.clockwise.circle", title: String(localized: "Restart your Mac"),
                              detail: String(localized: "Your Mac has been running for \(Int(days)) days. A restart frees memory held by long-running processes, installs pending updates and clears temporary files."), isWarning: true)
        }
        if days >= 7 || (stats?.swapUsed ?? 0) > 4_000_000_000 {
            return BatteryTip(id: "uptime", symbol: "arrow.clockwise.circle", title: String(localized: "A restart would help"),
                              detail: String(localized: "A restart once a week keeps memory and swap low. Save your work, then choose Restart from the Apple menu."))
        }
        return nil
    }
}

struct MemoryView: View {
    @Bindable var model: MemoryModel
    @AppStorage("memoryShowsShare") private var showsShare = false
    @State private var pendingQuit: MemoryRow?

    var body: some View {
        VStack(spacing: 0) {
            header.padding(20)
            Divider()
            table
        }
        .navigationTitle(SidebarItem.memory.title)
        .navigationSubtitle(model.period == .now ? String(localized: "Updated every 3 seconds") : String(localized: "Average memory while each app runs"))
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Period", selection: $model.period) {
                    ForEach(MemoryModel.Period.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            ToolbarItem {
                Picker("Show", selection: $showsShare) {
                    Text("Bytes").tag(false)
                    Text("% of Memory").tag(true)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .help("Show each app's memory, or its share of this Mac's memory")
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 28) {
            MemoryGauge(stats: model.stats).frame(width: 120, height: 120)
            VStack(alignment: .leading, spacing: 6) {
                if let stats = model.stats {
                    Text(pressureTitle(stats.pressure)).font(.title3.weight(.semibold))
                    Text("\(Format.bytes(stats.used)) used of \(Format.bytes(stats.total))").foregroundStyle(.secondary)
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                        GridRow { Text("Apps").foregroundStyle(.secondary); Text(Format.bytes(stats.appMemory)).monospacedDigit() }
                        GridRow { Text("Compressed").foregroundStyle(.secondary); Text(Format.bytes(stats.compressed)).monospacedDigit() }
                        GridRow { Text("Swap").foregroundStyle(.secondary); Text(Format.bytes(stats.swapUsed)).monospacedDigit() }
                    }
                    .font(.callout)
                }
            }
            Divider().frame(height: 100)
            VStack(alignment: .leading, spacing: 6) {
                Label("Running for \(Uptime.text(since: model.bootDate))", systemImage: "clock")
                    .font(.callout.weight(.medium))
                if let tip = Uptime.advice(since: model.bootDate, stats: model.stats) {
                    Text(tip.title).font(.callout.weight(.semibold)).foregroundStyle(tip.isWarning ? Color.orange : Color.primary)
                    Text(tip.detail).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                } else {
                    Text("Recently restarted. Nothing to do.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 320, alignment: .leading)
            Spacer(minLength: 0)
        }
    }

    private var table: some View {
        let rows = model.shownRows
        let maximum = rows.first?.memory ?? 1
        let total = model.stats?.total ?? Double(ProcessInfo.processInfo.physicalMemory)
        return Table(Array(rows.prefix(80))) {
            TableColumn("App") { row in
                HStack(spacing: 8) {
                    UsageIcon(row: UsageRow(id: row.id, name: row.name, appPath: row.appPath, counters: .zero))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ProcessNames.display(row.name)).lineLimit(1)
                        if row.processes > 1 {
                            Text("\(row.processes) processes").font(.caption).foregroundStyle(.secondary)
                        } else if row.appPath == nil {
                            Text(ProcessNames.display(row.name) == row.name ? String(localized: "Background process") : row.name)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .help(row.appPath ?? row.id)
            }
            TableColumn(model.period == .now ? String(localized: "Memory") : String(localized: "Average Memory")) { row in
                HStack(spacing: 8) {
                    Text(showsShare ? "\((row.memory / max(total, 1) * 100).formatted(.number.precision(.fractionLength(1)))) %" : Format.bytes(row.memory))
                        .monospacedDigit().frame(width: 84, alignment: .trailing)
                    UsageBar(fraction: maximum > 0 ? row.memory / maximum : 0)
                }
            }
            .width(min: 180, ideal: 260)
            TableColumn("Level") { row in
                LevelBadge(level: UsageLevel.memory(row.memory, total: total))
                    .help(String(localized: "\(Int((row.memory / max(total, 1) * 100).rounded())) % of this Mac's memory"))
            }
            .width(min: 70, ideal: 80)
            TableColumn("") { row in
                if let path = row.appPath, !path.hasPrefix("/System/"), model.period == .now {
                    Button("Quit") { pendingQuit = row }.controlSize(.small)
                }
            }
            .width(60)
        }
        .confirmationDialog(String(localized: "Quit \(pendingQuit?.name ?? "")?"), isPresented: Binding(get: { pendingQuit != nil }, set: { if !$0 { pendingQuit = nil } })) {
            Button("Quit") { if let row = pendingQuit { model.quit(row) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The app is asked to quit normally, so it can offer to save your work first.")
        }
        .overlay {
            if rows.isEmpty {
                if model.period == .now {
                    ProgressView()
                } else if !UserDefaults.standard.bool(forKey: SharedSettings.historyEnabled) {
                    ContentUnavailableView("History Is Off", systemImage: "clock.badge.xmark",
                                           description: Text("Turn on history in Settings › Activity to see memory over hours and days."))
                } else {
                    ContentUnavailableView("No Data Yet", systemImage: "memorychip",
                                           description: Text("The agent records memory every few minutes. Come back a little later."))
                }
            }
        }
    }

    private func pressureTitle(_ pressure: MemoryStats.Pressure) -> String {
        switch pressure {
        case .normal: String(localized: "Memory is fine")
        case .warning: String(localized: "Memory is under pressure")
        case .critical: String(localized: "Memory is very tight")
        }
    }
}

struct MemoryGauge: View {
    let stats: MemoryStats?
    var compact = false

    var body: some View {
        let ratio = stats?.usedRatio ?? 0
        let color: Color = switch stats?.pressure {
        case .critical: .red
        case .warning: .orange
        default: .green
        }
        ZStack {
            Circle().stroke(.quaternary, lineWidth: compact ? 6 : 12)
            Circle().trim(from: 0, to: ratio)
                .stroke(color, style: StrokeStyle(lineWidth: compact ? 6 : 12, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.4), value: ratio)
            if compact {
                Text("\(Int((ratio * 100).rounded()))").font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit()
            } else {
                VStack(spacing: 0) {
                    Text("\(Int((ratio * 100).rounded())) %").font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("used").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Memory used \(Int((ratio * 100).rounded())) %"))
    }
}
