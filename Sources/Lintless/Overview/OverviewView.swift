import LintlessCore
import SwiftUI

struct DiskSpace {
    var name: String
    var total: Int64
    var available: Int64

    var used: Int64 { max(0, total - available) }
    var freeRatio: Double { total > 0 ? Double(available) / Double(total) : 1 }

    static func current() -> DiskSpace? {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedNameKey]
        guard let values = try? URL(fileURLWithPath: FileScanner.home).resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity else { return nil }
        return DiskSpace(name: values.volumeLocalizedName ?? "Macintosh HD", total: Int64(total), available: values.volumeAvailableCapacityForImportantUsage ?? 0)
    }
}

struct Insight: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let detail: String
    var target: SidebarItem?
    var isWarning = false
    var openTrash = false
}

struct OverviewView: View {
    @Environment(AppModel.self) private var model
    @State private var disk = DiskSpace.current()
    @State private var battery: BatteryStatus?
    @State private var usage: [UsageRow] = []
    @State private var trashSize: Int64 = 0
    @State private var trashCount = 0
    @State private var cleaned = CleanHistory.Summary()

    private var cleanModules: [(SidebarItem, CleanModel)] {
        [(.junk, model.junk), (.developer, model.developer), (.largeFiles, model.largeFiles), (.duplicates, model.duplicates)]
            .filter { model.isEnabled($0.0) }
    }

    private var reclaimable: Int64 {
        [model.junk, model.developer].filter { $0.scannedAt != nil }.reduce(0) { $0 + $1.selectedSize }
    }

    private var isScanning: Bool {
        model.junk.phase == .scanning || model.developer.phase == .scanning || model.updates.isChecking
    }

    var body: some View {
        Form {
            if !UserDefaults.standard.bool(forKey: AppSettings.setupDoneKey) {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles.rectangle.stack").font(.title2).foregroundStyle(.tint).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Set up Lintless in a minute").font(.headline)
                            Text("Choose the sections you need, the reminders you want and run a first scan.").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Set Up…") { model.showingSetup = true }.buttonStyle(.borderedProminent)
                    }
                    .padding(.vertical, 4)
                }
            }

            Section { header }

            let insights = buildInsights()
            if !insights.isEmpty {
                Section("Recommendations") {
                    ForEach(insights) { InsightRow(insight: $0) }
                }
            }

            if !cleanModules.isEmpty {
                Section("Can Be Removed") {
                    ForEach(cleanModules, id: \.0) { item, module in
                        ModuleRow(item: item, value: summary(module))
                    }
                }
            }

            Section {
                if cleaned.cleanups == 0 {
                    Text("Nothing cleaned yet. What you remove with Lintless adds up here.").foregroundStyle(.secondary)
                } else {
                    SectionHeader(value: Format.bytes(cleaned.freed),
                                  caption: String(localized: "freed in \(cleaned.cleanups) cleanups, \(cleaned.items) items"),
                                  detail: cleaned.last.map { String(localized: "Last cleanup \(Format.relative($0))") }, padded: false)
                    ForEach(cleaned.bySource.sorted { $0.value > $1.value }, id: \.key) { source, freed in
                        LabeledContent(CleanedSource.title(source)) {
                            Text(Format.bytes(freed)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Cleaned with Lintless")
            }

            if model.isEnabled(.energy) {
                Section {
                    TopUsageList(rows: usage, metric: .energy)
                } header: {
                    SectionLink(title: String(localized: "Most Energy Used Today"), target: .energy)
                }
            }

            if model.isEnabled(.network) {
                Section {
                    TopUsageList(rows: usage, metric: .network)
                } header: {
                    SectionLink(title: String(localized: "Most Data Used Today"), target: .network)
                }
            }

            if model.isEnabled(.memory) {
                Section {
                    MemorySummary(model: model.memory)
                } header: {
                    SectionLink(title: String(localized: "Memory Right Now"), target: .memory)
                }
            }

            Section("Your Mac") {
                LabeledContent {
                    Text(Uptime.text(since: model.memory.bootDate)).foregroundStyle(.secondary)
                } label: {
                    Label {
                        Text("Running since the last restart").foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: "clock").foregroundStyle(.secondary).frame(width: 24)
                    }
                }
                if model.isEnabled(.updates) {
                    ModuleRow(item: .updates, value: model.updates.checkedAt == nil ? String(localized: "Not checked yet") : String(localized: "\(model.updates.count) available"))
                }
                if model.isEnabled(.battery), let battery {
                    ModuleRow(item: .battery, value: batterySummary(battery))
                }
                if model.isEnabled(.loginItems) {
                    ModuleRow(item: .loginItems, value: loginSummary)
                }
                if model.isEnabled(.diskMap) {
                    ModuleRow(item: .diskMap, value: String(localized: "See what takes the most space"))
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(SidebarItem.overview.title)
        .toolbar {
            ToolbarItem {
                Button("Scan Again", systemImage: "arrow.clockwise") { scanAll() }
                    .disabled(isScanning).help("Scan Junk and Developer Files")
            }
        }
        .task { await refresh() }
        .onChange(of: model.junk.report?.freed) { disk = DiskSpace.current() }
        .onChange(of: model.developer.report?.freed) { disk = DiskSpace.current() }
    }

    private var header: some View {
        HStack(spacing: 32) {
            if let disk {
                DiskRing(disk: disk, reclaimable: reclaimable).frame(width: 168, height: 168)
            }
            VStack(alignment: .leading, spacing: 8) {
                if let disk {
                    Text(disk.name).font(.title2.weight(.semibold))
                    Text("\(Format.bytes(disk.used)) used of \(Format.bytes(disk.total))").foregroundStyle(.secondary)
                    if reclaimable > 0 {
                        Label("\(Format.bytes(reclaimable)) can be freed", systemImage: "arrow.uturn.backward.circle")
                            .foregroundStyle(.tint)
                    }
                }
                Button {
                    scanAll()
                } label: {
                    if isScanning {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Scanning…") }
                    } else {
                        Text("Scan My Mac")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(isScanning)
                .padding(.top, 8)
                Text("Reads only. Nothing is removed until you choose.").font(.caption).foregroundStyle(.secondary)
                if cleaned.freed > 0 {
                    Label("\(Format.bytes(cleaned.freed)) freed with Lintless so far", systemImage: "sparkles")
                        .font(.caption)
                        .foregroundStyle(.tint)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
    }

    private func scanAll() {
        if model.isEnabled(.junk) { model.junk.scan() }
        if model.isEnabled(.developer) { model.developer.scan() }
        if model.isEnabled(.updates) { model.updates.check() }
        if model.isEnabled(.loginItems) { model.loginItems.load() }
        if model.isEnabled(.security) { model.security.scan() }
    }

    private func refresh() async {
        disk = DiskSpace.current()
        cleaned = await Task.detached(priority: .utility) { CleanHistory.summary(CleanHistory.load()) }.value
        if model.isEnabled(.memory) { await model.memory.refresh() }
        if model.isEnabled(.loginItems) { model.loginItems.loadIfNeeded() }
        if model.isEnabled(.updates) { model.updates.checkIfNeeded() }
        async let batteryStatus = Battery.read()
        let start = Calendar.current.startOfDay(for: Date())
        let rows = await Task.detached(priority: .utility) { () -> [UsageRow] in
            let history = UsageHistory.load()
            return history.totals(since: start).map { key, counters in
                let identity = history.apps[key]
                return UsageRow(id: key, name: identity?.name ?? (key as NSString).lastPathComponent, appPath: identity?.appPath, counters: counters)
            }
        }.value
        let trash = await Task.detached(priority: .utility) { () -> (Int64, Int, Bool) in
            let path = FileScanner.home + "/.Trash"
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return (0, 0, false) }
            let count = names.filter { $0 != ".DS_Store" && $0 != ".localized" }.count
            return (FileScanner.allocatedSize(ofPath: path), count, true)
        }.value
        usage = rows
        trashSize = trash.0
        trashCount = trash.1
        battery = await batteryStatus
    }

    private func summary(_ module: CleanModel) -> String {
        switch module.phase {
        case .idle: String(localized: "Not scanned yet")
        case .scanning: String(localized: "Scanning…")
        default: module.totalSize == 0 ? String(localized: "Nothing found") : String(localized: "\(Format.bytes(module.totalSize)) found")
        }
    }

    private func batterySummary(_ battery: BatteryStatus) -> String {
        guard let capacity = battery.maximumCapacity else { return "\(battery.charge) %" }
        return String(localized: "Maximum capacity \(capacity) %")
    }

    private var loginSummary: String {
        let items = model.loginItems.items
        guard !items.isEmpty else { return String(localized: "Not checked yet") }
        let active = items.filter { !$0.isDisabled && ($0.runsAtLoad || $0.keepsAlive) }.count + model.loginItems.openAtLogin.count
        return String(localized: "\(active) start with your Mac")
    }

    private func buildInsights() -> [Insight] {
        var insights: [Insight] = []
        if let disk, disk.freeRatio < 0.1 {
            insights.append(Insight(id: "disk", symbol: "externaldrive.badge.exclamationmark", title: String(localized: "Your disk is almost full"),
                                    detail: String(localized: "Only \(Format.bytes(disk.available)) left. macOS needs free space for updates, swap and snapshots."),
                                    target: model.isEnabled(.diskMap) ? .diskMap : nil, isWarning: true))
        }
        if model.junk.scannedAt == nil && model.developer.scannedAt == nil && model.isEnabled(.junk) {
            insights.append(Insight(id: "scan", symbol: "magnifyingglass", title: String(localized: "Run a first scan"),
                                    detail: String(localized: "Scan My Mac looks for caches, logs and build folders. It only reads."), target: .junk))
        }
        for (item, module) in [(SidebarItem.junk, model.junk), (.developer, model.developer)] where module.selectedSize > 1_000_000_000 {
            insights.append(Insight(id: "clean-\(item.rawValue)", symbol: item.symbol, title: String(localized: "\(Format.bytes(module.selectedSize)) ready in \(item.title)"),
                                    detail: String(localized: "Review the selection and move it to the Trash."), target: item))
        }
        if let macOS = model.updates.updates.first(where: { $0.source == .system && $0.name.hasPrefix("macOS") }) {
            insights.insert(Insight(id: "macos", symbol: "apple.logo", title: String(localized: "\(macOS.name) is available"),
                                    detail: String(localized: "Your Mac is not up to date. System updates fix security issues and improve battery life. Save your work, the Mac restarts to install it."),
                                    target: .updates, isWarning: true), at: 0)
        }
        if model.updates.count > 0 {
            insights.append(Insight(id: "updates", symbol: "arrow.down.app", title: String(localized: "\(model.updates.count) updates available"),
                                    detail: String(localized: "Updates fix security issues. Install them when you have a moment."), target: .updates))
        }
        if let battery {
            for tip in BatteryAdvice.tips(for: battery) where tip.isWarning || tip.id == "optimized" {
                insights.append(Insight(id: "battery-\(tip.id)", symbol: tip.symbol, title: tip.title, detail: tip.detail, target: .battery, isWarning: tip.isWarning))
            }
        }
        if let top = usage.filter({ $0.appPath.map { !$0.hasPrefix("/System/") } ?? false }).max(by: { $0.counters.energy < $1.counters.energy }) {
            let total = usage.reduce(0) { $0 + $1.counters.energy }
            if total > 0, top.counters.energy / total > 0.3, model.isEnabled(.energy) {
                let share = Int((top.counters.energy / total * 100).rounded())
                insights.append(Insight(id: "energy", symbol: "bolt", title: String(localized: "\(ProcessNames.display(top.name)) used \(share) % of the energy today"),
                                        detail: String(localized: "If you weren't using it much, check its settings or quit it when you don't need it."), target: .energy))
            }
        }
        let orphans = model.loginItems.items.filter { LaunchOwner.resolve($0).programMissing }.count
        if orphans > 0 {
            insights.append(Insight(id: "orphans", symbol: "questionmark.app.dashed", title: String(localized: "\(orphans) login items point to missing apps"),
                                    detail: String(localized: "They try to start programs that are gone. You can move them to the Trash."), target: .loginItems, isWarning: true))
        }
        if let tip = Uptime.advice(since: model.memory.bootDate, stats: model.memory.stats) {
            insights.append(Insight(id: tip.id, symbol: tip.symbol, title: tip.title, detail: tip.detail, isWarning: tip.isWarning))
        }
        if let stats = model.memory.stats, stats.pressure != .normal {
            insights.insert(Insight(id: "memory", symbol: "memorychip", title: String(localized: "Memory is running low"),
                                    detail: String(localized: "Apps slow down when macOS has to compress and swap. Quit the apps that use the most memory."), target: .memory, isWarning: true), at: 0)
        }
        if let release = model.lintlessUpdate {
            insights.insert(Insight(id: "lintless-update", symbol: "arrow.down.circle", title: String(localized: "Lintless \(release.version) is available"),
                                    detail: String(localized: "Get the latest code from GitHub and build it again with make run.")), at: 0)
        }
        if model.security.highCount > 0 {
            insights.insert(Insight(id: "security", symbol: "exclamationmark.shield", title: String(localized: "\(model.security.highCount) suspicious items found"),
                                    detail: String(localized: "Something matches the signs of a miner or a program pretending to be macOS. Review it now."), target: .security, isWarning: true), at: 0)
        }
        if trashCount > 0 {
            insights.append(Insight(id: "trash", symbol: "trash.circle",
                                    title: String(localized: "The Trash holds \(trashCount) items, \(Format.bytes(trashSize))"),
                                    detail: String(localized: "That space comes back only once you empty it in Finder. Check it first, Lintless never empties it for you."),
                                    openTrash: true))
        }
        if !UserDefaults.standard.bool(forKey: SharedSettings.historyEnabled), model.isEnabled(.energy) {
            insights.append(Insight(id: "history", symbol: "clock.arrow.circlepath", title: String(localized: "Energy history is off"),
                                    detail: String(localized: "Turn it on in Settings › Activity to see which apps drained the battery over the day.")))
        }
        return insights.filter { $0.target.map(model.isEnabled) ?? true }
    }
}

struct MemorySummary: View {
    let model: MemoryModel

    var body: some View {
        if let stats = model.stats {
            HStack(spacing: 16) {
                MemoryGauge(stats: stats, compact: true).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Format.bytes(stats.used)) used of \(Format.bytes(stats.total))")
                    Text(stats.swapUsed > 0 ? String(localized: "Swap \(Format.bytes(stats.swapUsed))") : String(localized: "No swap in use"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(Array(model.rows.prefix(5))) { row in
                HStack(spacing: 10) {
                    UsageIcon(row: UsageRow(id: row.id, name: row.name, appPath: row.appPath, counters: .zero))
                    Text(ProcessNames.display(row.name)).lineLimit(1).frame(width: 180, alignment: .leading)
                    UsageBar(fraction: row.memory / max(model.rows.first?.memory ?? 1, 1))
                    Text(Format.bytes(row.memory)).monospacedDigit().foregroundStyle(.secondary).frame(width: 84, alignment: .trailing)
                }
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }
}

struct InsightRow: View {
    @Environment(AppModel.self) private var model
    let insight: Insight

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: insight.symbol)
                .font(.title3)
                .foregroundStyle(insight.isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(insight.title).font(.body.weight(.medium))
                Text(insight.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let target = insight.target {
                Button("Review") { model.section = target }
                    .accessibilityLabel(Text("Review \(insight.title)"))
            } else if insight.openTrash {
                Button("Open Trash") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: FileScanner.home + "/.Trash"))
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct SectionLink: View {
    @Environment(AppModel.self) private var model
    let title: String
    let target: SidebarItem

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button("Details") { model.section = target }.buttonStyle(.link).font(.callout)
        }
    }
}

struct TopUsageList: View {
    let rows: [UsageRow]
    let metric: ActivityView.Metric

    private func value(_ row: UsageRow) -> Double {
        let seconds = max(60, Date().timeIntervalSince(Calendar.current.startOfDay(for: Date())))
        return metric == .energy ? Format.impactScore(energy: row.counters.energy, cpu: row.counters.cpu, seconds: seconds) : row.counters.received + row.counters.sent
    }

    var body: some View {
        let top = rows.filter { value($0) > 0 }.sorted { value($0) > value($1) }.prefix(5)
        let maximum = top.first.map(value) ?? 1
        if top.isEmpty {
            Text(UserDefaults.standard.bool(forKey: SharedSettings.historyEnabled)
                 ? String(localized: "No measures yet today. The agent records one every few minutes.")
                 : String(localized: "History is off. Turn it on in Settings › Activity."))
                .foregroundStyle(.secondary)
        } else {
            ForEach(Array(top)) { row in
                HStack(spacing: 10) {
                    UsageIcon(row: row)
                    Text(ProcessNames.display(row.name)).lineLimit(1).frame(width: 180, alignment: .leading)
                    UsageBar(fraction: value(row) / maximum)
                    Text(metric == .energy ? Format.impact(value(row)) : Format.bytes(value(row)))
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 84, alignment: .trailing)
                }
            }
        }
    }
}

struct UsageIcon: View {
    let row: UsageRow

    var body: some View {
        if let path = row.appPath {
            FileIcon(path: path)
        } else {
            Image(systemName: "gearshape").frame(width: 20, height: 20).foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }
}

struct ModuleRow: View {
    @Environment(AppModel.self) private var model
    let item: SidebarItem
    let value: String

    var body: some View {
        Button {
            model.section = item
        } label: {
            HStack {
                Label {
                    Text(item.title).foregroundStyle(.primary)
                } icon: {
                    Image(systemName: item.symbol).foregroundStyle(.secondary).frame(width: 24)
                }
                Spacer()
                Text(value).foregroundStyle(.secondary).monospacedDigit()
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct DiskRing: View {
    let disk: DiskSpace
    let reclaimable: Int64

    var body: some View {
        let used = disk.total > 0 ? Double(disk.used) / Double(disk.total) : 0
        let freeable = disk.total > 0 ? min(used, Double(reclaimable) / Double(disk.total)) : 0
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 16)
            Circle()
                .trim(from: 0, to: used)
                .stroke(disk.freeRatio < 0.1 ? Color.orange.opacity(0.8) : Color.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle()
                .trim(from: max(0, used - freeable), to: used)
                .stroke(.tint, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.smooth(duration: 0.6), value: freeable)
            VStack(spacing: 2) {
                Text(Format.bytes(disk.available))
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("available").font(.callout).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(Format.bytes(disk.available)) available of \(Format.bytes(disk.total))"))
    }
}

enum ProcessNames {
    static func display(_ name: String) -> String {
        switch name {
        case "kernel_task": String(localized: "macOS kernel")
        case "WindowServer": String(localized: "Display (WindowServer)")
        case "mds", "mds_stores", "mdworker", "mdworker_shared", "mdbulkimport": String(localized: "Spotlight indexing")
        case "mDNSResponder": String(localized: "Network name lookup")
        case "nsurlsessiond": String(localized: "Background downloads")
        case "softwareupdated": String(localized: "Software Update")
        case "cloudd", "bird", "fileproviderd": String(localized: "iCloud sync")
        case "photoanalysisd", "mediaanalysisd", "photolibraryd": String(localized: "Photos analysis")
        case "backupd", "backupd-helper": String(localized: "Time Machine")
        case "com.apple.WebKit.WebContent", "com.apple.WebKit.Networking", "com.apple.WebKit.GPU": String(localized: "Web pages (WebKit)")
        case "apsd": String(localized: "Push notifications")
        case "coreaudiod": String(localized: "Audio")
        case "bluetoothd": String(localized: "Bluetooth")
        case "airportd", "wifid", "wifip2pd": String(localized: "Wi-Fi")
        case "sharingd", "rapportd": String(localized: "AirDrop and Continuity")
        case "locationd": String(localized: "Location Services")
        case "trustd": String(localized: "Certificate checks")
        case "launchd": String(localized: "System launcher")
        case "UserEventAgent": String(localized: "System events (UserEventAgent)")
        case "Lintless History", "LintlessAgent": String(localized: "Lintless history")
        case "siriactionsd", "siriknowledged", "assistantd", "siriinferenced", "SiriNCService": String(localized: "Siri")
        case "spotlightknowledged", "corespotlightd", "spotlightknowledge": String(localized: "Spotlight indexing")
        case "deleted": String(localized: "Storage cleanup")
        case "NotificationCenter", "usernoted", "UserNotificationCenter": String(localized: "Notifications")
        case "dataaccessd": String(localized: "Calendar and contacts sync")
        case "homed": String(localized: "Home")
        case "chronod", "ThemeWidgetControlViewService": String(localized: "Widgets")
        case "SecurityPrivacyExtension", "GeneralSettings", "AppleIDSettings", "FamilySettings": String(localized: "System Settings")
        case "ControlCenter": String(localized: "Control Center")
        case "ReportCrash": String(localized: "Crash reports")
        case "loginwindow": String(localized: "Login window")
        case "AppleSpell": String(localized: "Spelling")
        case "StatusKitAgent": String(localized: "Focus status sharing")
        case "mlhostd": String(localized: "On-device machine learning")
        case "WiFiAgent": String(localized: "Wi-Fi")
        case "imagent": String(localized: "Messages")
        case "appstoreagent", "SetStoreUpdateService": String(localized: "App Store")
        case "duetexpertd", "suggestd": String(localized: "Siri Suggestions")
        case "corespeechd": String(localized: "Siri")
        case "com.apple.appkit.xpc.openAndSavePanelService": String(localized: "Open and Save dialogs")
        case "amsaccountsd": String(localized: "Apple Account")
        case "AccessibilityUIServer", "axassetsd": String(localized: "Accessibility")
        case "cloudphotod": String(localized: "iCloud Photos")
        case "callservicesd": String(localized: "Phone and FaceTime calls")
        case "CursorUIViewService": String(localized: "Text cursor")
        case "WallpaperAerialsExtension": String(localized: "Wallpaper")
        case "iCloudNotificationAgent": String(localized: "iCloud sync")
        case "fontd": String(localized: "Fonts")
        case "weatherd": String(localized: "Weather")
        case "lsd": String(localized: "App database")
        case "WindowManager": String(localized: "Stage Manager and windows")
        case "SafariBookmarksSyncAgent": String(localized: "Safari sync")
        case "searchpartyuseragent": String(localized: "Find My")
        case "transparencyd": String(localized: "Account security checks")
        case "CoreDeviceService": String(localized: "Connected devices")
        case "ScreenTimeAgent": String(localized: "Screen Time")
        case "QuickLookUIService": String(localized: "Quick Look")
        case "promotedcontentd": String(localized: "Apple ads")
        case "routined": String(localized: "Significant Locations")
        default:
            if name.hasPrefix("SoftwareUpdate") { String(localized: "Software Update") }
            else if name.hasPrefix("IMAutomaticHistory") { String(localized: "Messages") }
            else { readable(name) }
        }
    }

    static func readable(_ name: String) -> String {
        let parts = name.split(separator: ".")
        guard parts.count >= 3, let first = parts.first, first.count <= 4, first.allSatisfy(\.isLowercase) else { return name }
        if let app = AppNames.name(forBundleID: name) { return app }
        let last = String(parts.last ?? "")
        var words = ""
        for (index, char) in last.enumerated() {
            if index > 0, char.isUppercase, let previous = words.last, previous.isLowercase { words.append(" ") }
            words.append(char)
        }
        return words.isEmpty ? name : words
    }
}

enum CleanedSource {
    static func title(_ source: String) -> String {
        switch source {
        case "junk": SidebarItem.junk.title
        case "developer": SidebarItem.developer.title
        case "large-files": SidebarItem.largeFiles.title
        case "duplicates": SidebarItem.duplicates.title
        case "apps", "leftovers": SidebarItem.uninstaller.title
        case "security": SidebarItem.security.title
        case "loginItems": SidebarItem.loginItems.title
        case "diskMap": SidebarItem.diskMap.title
        default: String(localized: "Other")
        }
    }
}
