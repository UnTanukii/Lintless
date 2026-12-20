import Charts
import LintlessCore
import SwiftUI

struct ActivityView: View {
    enum Metric { case energy, network }

    @Bindable var model: ActivityModel
    let metric: Metric
    @AppStorage("activityShowsShare") private var showsShare = false

    var body: some View {
        VStack(spacing: 0) {
            if model.period != .now && !model.historyEnabled {
                ContentUnavailableView {
                    Label("History Is Off", systemImage: "clock.badge.xmark")
                } description: {
                    Text("Turn on history in Settings › Activity to see what used the most over hours and days.")
                } actions: {
                    SettingsLink { Text("Open Settings…") }
                }
            } else {
                if model.period != .now { chart.padding(.horizontal, 20).padding(.top, 16) }
                table
            }
        }
        .navigationTitle(metric == .energy ? SidebarItem.energy.title : SidebarItem.network.title)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Period", selection: $model.period) {
                    ForEach(ActivityModel.Period.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
            }
            ToolbarItem {
                Picker("Show", selection: $showsShare) {
                    Text(metric == .energy ? String(localized: "Impact") : String(localized: "Bytes")).tag(false)
                    Text("% of Total").tag(true)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .help("Show each app's value, or its share of what all apps used")
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
        .onChange(of: model.period) { model.start() }
    }

    private var subtitle: String {
        if model.period == .now { return String(localized: "Updated every 2 seconds") }
        if let start = model.historyStart { return String(localized: "Recorded since \(start.formatted(date: .abbreviated, time: .shortened))") }
        return ""
    }

    private var sortedRows: [UsageRow] {
        model.rows.sorted { value($0) > value($1) }.prefix(80).map { $0 }
    }

    private var periodSeconds: Double {
        model.period == .now ? max(model.interval, 0.1) : max(60, Date().timeIntervalSince(model.period.start))
    }

    private func value(_ row: UsageRow) -> Double {
        metric == .energy ? Format.impactScore(energy: row.counters.energy, cpu: row.counters.cpu, seconds: periodSeconds) : row.counters.received + row.counters.sent
    }

    private var table: some View {
        let rows = sortedRows
        let maximum = rows.first.map(value) ?? 1
        let total = model.rows.reduce(0) { $0 + value($1) }
        return Table(rows) {
            TableColumn("App") { row in
                HStack(spacing: 8) {
                    UsageIcon(row: row)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ProcessNames.display(row.name)).lineLimit(1)
                        if row.appPath == nil {
                            Text(ProcessNames.display(row.name) == row.name ? String(localized: "Background process") : row.name)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .help(row.appPath ?? row.id)
            }
            TableColumn(metric == .energy ? (model.period == .now ? String(localized: "Energy Impact") : String(localized: "Average Impact")) : String(localized: "Total")) { row in
                HStack(spacing: 8) {
                    Text(showsShare ? shareText(value(row), total: total) : primary(row))
                        .monospacedDigit().frame(width: 84, alignment: .trailing)
                    UsageBar(fraction: maximum > 0 ? value(row) / maximum : 0)
                }
            }
            .width(min: 180, ideal: 240)
            TableColumn("Level") { row in
                LevelBadge(level: UsageLevel.share(total > 0 ? value(row) / total : 0))
                    .help(String(localized: "\(shareText(value(row), total: total)) of what all apps used"))
            }
            .width(min: 70, ideal: 80)
            if metric == .energy {
                TableColumn("CPU Time") { row in
                    Text(model.period == .now ? cpuPercent(row) : Format.duration(nanoseconds: row.counters.cpu))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 100)
            } else {
                TableColumn("Received") { row in Text(networkText(row.counters.received)).monospacedDigit().foregroundStyle(.secondary) }
                    .width(min: 80, ideal: 100)
                TableColumn("Sent") { row in Text(networkText(row.counters.sent)).monospacedDigit().foregroundStyle(.secondary) }
                    .width(min: 80, ideal: 100)
            }
        }
        .overlay {
            if rows.isEmpty {
                if model.period == .now { ProgressView() } else {
                    ContentUnavailableView("No Data Yet", systemImage: "chart.bar", description: Text("The agent records a measure every few minutes. Come back a little later."))
                }
            }
        }
    }

    private func primary(_ row: UsageRow) -> String {
        switch metric {
        case .energy:
            return Format.impact(value(row))
        case .network:
            return networkText(row.counters.received + row.counters.sent)
        }
    }

    private func shareText(_ value: Double, total: Double) -> String {
        guard total > 0 else { return "0 %" }
        let percent = value / total * 100
        return percent < 0.1 && percent > 0 ? "< \(0.1.formatted()) %" : "\((percent).formatted(.number.precision(.fractionLength(0...1)))) %"
    }

    private func networkText(_ bytes: Double) -> String {
        model.period == .now ? Format.rate(bytesPerSecond: bytes / max(model.interval, 0.1)) : Format.bytes(bytes)
    }

    private func cpuPercent(_ row: UsageRow) -> String {
        let percent = row.counters.cpu / 1e9 / max(model.interval, 0.1) * 100
        return "\(percent.formatted(.number.precision(.fractionLength(0...1)))) %"
    }

    private var chart: some View {
        Chart(model.hourly, id: \.hour) { point in
            BarMark(
                x: .value("Hour", point.hour, unit: .hour),
                y: .value("Value", metric == .energy ? Format.impactScore(energy: point.counters.energy, cpu: point.counters.cpu, seconds: 3600) : (point.counters.received + point.counters.sent) / 1e6)
            )
            .foregroundStyle(.tint)
            .cornerRadius(2)
        }
        .chartYAxisLabel(metric == .energy ? String(localized: "Impact") : String(localized: "MB"))
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 6)) { _ in AxisGridLine(); AxisValueLabel(format: model.period == .week ? .dateTime.weekday(.abbreviated) : .dateTime.hour()) } }
        .frame(height: 120)
        .accessibilityLabel(metric == .energy ? Text("Energy used per hour") : Text("Data transferred per hour"))
    }
}

struct UsageBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.quaternary)
                .overlay(alignment: .leading) {
                    Capsule().fill(.tint).frame(width: max(2, proxy.size.width * min(1, fraction)))
                }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}
