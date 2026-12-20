import AppKit
import SwiftUI

struct BatteryView: View {
    @State private var status: BatteryStatus?
    @State private var loaded = false

    var body: some View {
        Group {
            if let status {
                content(status)
            } else if loaded {
                ContentUnavailableView("No Battery", systemImage: "powerplug", description: Text("This Mac runs on mains power only."))
            } else {
                ProgressView()
            }
        }
        .navigationTitle(SidebarItem.battery.title)
        .toolbar {
            ToolbarItem {
                Button("Battery Settings…", systemImage: "gearshape") { openBatterySettings() }
                    .help("Open Battery in System Settings")
            }
        }
        .task {
            while !Task.isCancelled {
                status = await Battery.read()
                loaded = true
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func content(_ status: BatteryStatus) -> some View {
        Form {
            Section {
                HStack(spacing: 24) {
                    BatteryGauge(level: status.charge, limit: status.chargeLimit)
                        .frame(width: 120, height: 120)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(powerState(status)).font(.title3.weight(.semibold))
                        if let capacity = status.maximumCapacity {
                            Text("Holds \(capacity) % of its original charge").foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }
                .padding(.vertical, 8)
            }

            Section("Health") {
                LabeledContent("Maximum capacity") {
                    Text(status.maximumCapacity.map { "\($0) %" } ?? String(localized: "Unknown")).monospacedDigit()
                }
                LabeledContent("Condition") {
                    Text(condition(status.condition))
                        .foregroundStyle(isServiceRecommended(status) ? Color.orange : .secondary)
                }
                LabeledContent("Charge cycles") {
                    Text("\(status.cycleCount) of about \(status.designCycles)").monospacedDigit()
                }
                if let temperature = status.temperature {
                    LabeledContent("Temperature") {
                        Text(Measurement(value: temperature, unit: UnitTemperature.celsius).formatted(.measurement(width: .abbreviated, numberFormatStyle: .number.precision(.fractionLength(0)))))
                            .monospacedDigit()
                    }
                }
            }

            Section {
                LabeledContent("Optimized Battery Charging") {
                    Text(onOff(status.optimizedCharging)).foregroundStyle(.secondary)
                }
                LabeledContent("Charge limit") {
                    Text(limitText(status.chargeLimit)).foregroundStyle(.secondary)
                }
            } header: {
                Text("Charging Options")
            } footer: {
                HStack(alignment: .firstTextBaseline) {
                    Text("Only you can change these, in System Settings › Battery › Charging.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open Battery Settings…") { BatterySettings.open() }
                        .controlSize(.small)
                }
            }

            Section("Advice for This Mac") {
                ForEach(BatteryAdvice.tips(for: status)) { tip in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tip.title).font(.body.weight(.medium))
                            Text(tip.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: tip.symbol).foregroundStyle(tip.isWarning ? Color.orange : .secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func powerState(_ status: BatteryStatus) -> String {
        if status.isCharging { return String(localized: "Charging") }
        if status.isPluggedIn { return String(localized: "Plugged in, not charging") }
        return String(localized: "On battery")
    }

    private func condition(_ condition: BatteryStatus.Condition) -> String {
        switch condition {
        case .normal: String(localized: "Normal")
        case .serviceRecommended: String(localized: "Service recommended")
        case .unknown(let value): value.isEmpty ? String(localized: "Unknown") : value
        }
    }

    private func isServiceRecommended(_ status: BatteryStatus) -> Bool {
        if case .serviceRecommended = status.condition { return true }
        return false
    }

    private func onOff(_ value: Bool?) -> String {
        guard let value else { return String(localized: "Unknown") }
        return value ? String(localized: "On") : String(localized: "Off")
    }

    private func limitText(_ limit: Int?) -> String {
        guard let limit else { return String(localized: "Unknown") }
        return limit >= 100 ? String(localized: "Off") : "\(limit) %"
    }

    private func openBatterySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!)
    }
}

struct BatteryGauge: View {
    let level: Int
    let limit: Int?

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 12)
            Circle()
                .trim(from: 0, to: Double(level) / 100)
                .stroke(level <= 20 ? Color.orange : Color.green, style: StrokeStyle(lineWidth: 12, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if let limit, limit < 100 {
                Capsule()
                    .fill(.secondary)
                    .frame(width: 3, height: 16)
                    .offset(y: -60)
                    .rotationEffect(.degrees(Double(limit) / 100 * 360))
                    .accessibilityHidden(true)
            }
            Text("\(level) %")
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Battery charge \(level) %"))
    }
}

struct BatteryTip: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let detail: String
    var isWarning = false
}

enum BatteryAdvice {
    static func tips(for status: BatteryStatus) -> [BatteryTip] {
        var tips: [BatteryTip] = []
        if case .serviceRecommended = status.condition {
            tips.append(BatteryTip(id: "service", symbol: "exclamationmark.triangle", title: String(localized: "Have the battery checked"),
                                   detail: String(localized: "macOS reports that the battery needs service. An Apple Store or an authorized provider can replace it and bring back full runtime."), isWarning: true))
        } else if let capacity = status.maximumCapacity, capacity < 80 {
            tips.append(BatteryTip(id: "worn", symbol: "exclamationmark.triangle", title: String(localized: "The battery is worn"),
                                   detail: String(localized: "It now holds \(capacity) % of its original charge. Below 80 %, Apple considers a battery consumed. A replacement brings back full runtime."), isWarning: true))
        }
        if status.optimizedCharging == false {
            tips.append(BatteryTip(id: "optimized", symbol: "leaf", title: String(localized: "Turn on Optimized Battery Charging"),
                                   detail: String(localized: "macOS learns when you usually unplug and holds the charge at 80 % until shortly before. In Battery settings, click the info button next to Battery Health.")))
        }
        if let limit = status.chargeLimit, limit >= 100 {
            tips.append(BatteryTip(id: "limit", symbol: "gauge.with.dots.needle.67percent", title: String(localized: "Set a charge limit if you stay plugged in"),
                                   detail: String(localized: "A battery that sits at 100 % ages faster. If your Mac is on the charger most of the day, an 80 % limit in Battery settings slows that down.")))
        } else if let limit = status.chargeLimit {
            tips.append(BatteryTip(id: "limit-on", symbol: "checkmark.circle", title: String(localized: "Charge limit set to \(limit) %"),
                                   detail: String(localized: "Good for a Mac that stays plugged in. Raise it before a long day away from a charger.")))
        }
        if let temperature = status.temperature, temperature >= 35 {
            tips.append(BatteryTip(id: "heat", symbol: "thermometer.high", title: String(localized: "The battery is warm"),
                                   detail: String(localized: "Heat ages a battery more than anything else. Keep the vents clear, avoid charging in the sun or on a bed, and quit apps that keep the processor busy."), isWarning: true))
        }
        if status.designCycles > 0, Double(status.cycleCount) >= Double(status.designCycles) * 0.8 {
            tips.append(BatteryTip(id: "cycles", symbol: "arrow.triangle.2.circlepath", title: String(localized: "Close to its rated cycles"),
                                   detail: String(localized: "The battery has gone through \(status.cycleCount) of about \(status.designCycles) cycles. Expect less runtime from now on.")))
        }
        tips.append(BatteryTip(id: "storage", symbol: "archivebox", title: String(localized: "Storing your Mac for weeks"),
                               detail: String(localized: "Leave it at about 50 %, turned off, somewhere cool. A battery stored empty or full loses capacity.")))
        tips.append(BatteryTip(id: "updates", symbol: "arrow.down.circle", title: String(localized: "Keep macOS up to date"),
                               detail: String(localized: "Updates often improve how macOS charges and manages the battery.")))
        return tips
    }
}

enum BatterySettings {
    static func open() {
        let urls = ["x-apple.systempreferences:com.apple.Battery-Settings.extension",
                    "x-apple.systempreferences:com.apple.preference.battery"]
        for string in urls {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }
}
