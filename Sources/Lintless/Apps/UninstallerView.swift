import AppKit
import LintlessCore
import Observation
import SwiftUI

nonisolated struct AppRow: Identifiable, Hashable, Sendable {
    enum Source: Hashable, Sendable {
        case appStore, homebrew(String), website(String), apple, unknown
    }

    let app: InstalledApp
    var size: Int64?
    var lastOpened: Date?
    var source: Source = .unknown
    var energyPerDay: Double?
    var dataPerDay: Double?
    var id: String { app.id }
}

@Observable
final class UninstallerModel {
    nonisolated enum Mode: Hashable, Sendable { case apps, leftovers }

    var mode: Mode = .apps
    private(set) var apps: [AppRow] = []
    private(set) var isLoading = false
    var selectedID: String?
    var search = ""
    let detail = CleanModel(symbol: "xmark.bin") { _ in [] }
    let leftovers = CleanModel(symbol: "folder.badge.questionmark", cacheName: "leftovers") { _ in
        let installed = await AppInventory.installedApps()
        let items = await AppInventory.orphanedLeftovers(installed: installed) { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil
        }
        return items.isEmpty ? [] : [CleanGroup(kind: .appLeftovers, items: items)]
    }

    var filteredApps: [AppRow] {
        let visible = apps.filter { !$0.app.isApple || !$0.app.path.hasPrefix("/Applications/Utilities") }
        guard !search.isEmpty else { return visible }
        return visible.filter { $0.app.name.localizedCaseInsensitiveContains(search) }
    }

    var selectedApp: InstalledApp? { apps.first { $0.id == selectedID }?.app }

    func loadIfNeeded() { if apps.isEmpty && !isLoading { load() } }

    func load() {
        if mode == .leftovers { leftovers.scan(); return }
        isLoading = true
        Task {
            let installed = await AppInventory.installedApps()
            let casks = Homebrew.isInstalled ? await Homebrew.installedCaskApps() : [:]
            apps = await Task.detached(priority: .userInitiated) {
                let history = UsageHistory.load()
                let days = max(1, Double(Set(history.hours.keys.compactMap { Int($0).map { $0 / 24 } }).count))
                let totals = history.totals(since: .distantPast)
                return installed.map { app in
                    let usage = totals[app.path]
                    return AppRow(app: app, lastOpened: UninstallerModel.lastOpened(app.path),
                                  source: UninstallerModel.source(of: app, casks: casks),
                                  energyPerDay: usage.map { Format.impactScore(energy: $0.energy, cpu: $0.cpu, seconds: days * 86_400) },
                                  dataPerDay: usage.map { ($0.received + $0.sent) / days })
                }
            }.value
            isLoading = false
            let sizes = await installed.concurrentMap(width: 6) { app in (app.id, FileScanner.allocatedSize(ofPath: app.path)) }
            let byID = Dictionary(uniqueKeysWithValues: sizes)
            apps = apps.map { var row = $0; row.size = byID[row.id]; return row }
        }
    }

    func select(_ id: String?) {
        selectedID = id
        guard let app = selectedApp else { return }
        Task {
            let leftovers = await AppInventory.leftovers(for: app)
            guard selectedID == app.id else { return }
            let bundle = CleanItem(path: app.path, size: apps.first { $0.id == app.id }?.size ?? FileScanner.allocatedSize(ofPath: app.path))
            detail.replace(with: [CleanGroup(kind: .appLeftovers, items: [bundle] + leftovers, sorted: false)])
        }
    }

    func removeSelectedApp() {
        guard let app = selectedApp else { return }
        for running in NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID) { running.terminate() }
        detail.removeSelection()
        Task {
            while detail.phase == .removing { try? await Task.sleep(for: .milliseconds(100)) }
            if !FileScanner.exists(app.path) {
                apps.removeAll { $0.id == app.id }
                selectedID = nil
            }
        }
    }

    nonisolated static func source(of app: InstalledApp, casks: [String: String]) -> AppRow.Source {
        if app.fromAppStore { return .appStore }
        if let token = casks[(app.path as NSString).lastPathComponent] { return .homebrew(token) }
        if let item = MDItemCreate(nil, app.path as CFString),
           let origins = MDItemCopyAttribute(item, kMDItemWhereFroms) as? [String],
           let host = origins.compactMap({ URL(string: $0)?.host() }).first {
            return .website(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
        }
        if app.isApple { return .apple }
        return .unknown
    }

    nonisolated static func lastOpened(_ path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}

extension AppRow.Source {
    var label: String {
        switch self {
        case .appStore: String(localized: "App Store")
        case .homebrew: String(localized: "Homebrew")
        case .website(let host): host
        case .apple: String(localized: "Apple")
        case .unknown: String(localized: "Unknown origin")
        }
    }

    var detail: String {
        switch self {
        case .appStore: String(localized: "Installed from the App Store")
        case .homebrew(let token): String(localized: "Installed with Homebrew (\(token))")
        case .website(let host): String(localized: "Downloaded from \(host)")
        case .apple: String(localized: "Comes with macOS")
        case .unknown: String(localized: "macOS did not record where it came from")
        }
    }
}

struct UninstallerView: View {
    @Environment(AppModel.self) private var appModel
    @Bindable var model: UninstallerModel
    @State private var sortOrder = [KeyPathComparator(\AppRow.app.name)]
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Show", selection: $model.mode) {
                    Text("Installed Apps").tag(UninstallerModel.Mode.apps)
                    Text("Leftovers").tag(UninstallerModel.Mode.leftovers)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                if model.mode == .apps {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search Apps", text: $model.search)
                            .textFieldStyle(.plain)
                        if !model.search.isEmpty {
                            Button("Clear Search", systemImage: "xmark.circle.fill") { model.search = "" }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(width: 220)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            Divider()
            switch model.mode {
            case .apps:
                if model.apps.isEmpty {
                    ScanningView()
                } else {
                VStack(spacing: 0) {
                    SectionHeader(value: "\(model.filteredApps.count)",
                                  caption: String(localized: "apps installed, \(Format.bytes(model.apps.compactMap(\.size).reduce(0, +)))"),
                                  detail: appModel.updates.count > 0 ? String(localized: "\(appModel.updates.count) updates available") : nil)
                    Divider()
                    appsTable
                }
                }
            case .leftovers:
                CleanModuleView(model: model.leftovers, title: SidebarItem.uninstaller.title,
                                prompt: String(localized: "Looks in Library for support files, caches and preferences of apps that are no longer installed."),
                                expandedByDefault: true)
            }
        }
        .navigationTitle(SidebarItem.uninstaller.title)
        .toolbar {
            if model.mode == .apps { RescanButton(isBusy: model.isLoading) { model.load() } }
        }
        .onAppear {
            model.loadIfNeeded()
            if appModel.isEnabled(.updates) { appModel.updates.checkIfNeeded() }
        }
    }

    private func update(for row: AppRow) -> AvailableUpdate? {
        appModel.updates.updates.first { $0.appPath == row.app.path }
    }

    private var appsTable: some View {
        Table(sortedApps, selection: Binding(get: { model.selectedID }, set: { model.select($0) }), sortOrder: $sortOrder) {
            TableColumn("Name", value: \.app.name) { row in
                HStack(spacing: 8) {
                    FileIcon(path: row.app.path, size: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.app.name).lineLimit(1)
                        Text(row.source.label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .width(min: 180, ideal: 240)
            TableColumn("Version", value: \.app.version) { row in
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.app.version).monospacedDigit().lineLimit(1)
                    if let update = update(for: row) {
                        Text("\(update.latest) available").font(.caption).foregroundStyle(.tint).lineLimit(1)
                    }
                }
            }
            .width(min: 80, ideal: 110)
            TableColumn("Size", value: \.sizeSort) { row in
                Text(row.size.map(Format.bytes) ?? "").monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 64, ideal: 80)
            TableColumn("Energy Impact", value: \.energySort) { row in
                Text(row.energyPerDay.map { Format.impact($0) } ?? "").monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 100)
            TableColumn("Last Opened", value: \.lastOpenedSort) { row in
                Text(row.lastOpened.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? String(localized: "Never")).foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 110)
        }
        .overlay { if model.isLoading { ProgressView() } }
        .inspector(isPresented: .constant(model.selectedApp != nil)) {
            if let row = model.apps.first(where: { $0.id == model.selectedID }) {
                AppDetail(row: row, update: update(for: row), model: model.detail) { confirming = true }
                    .inspectorColumnWidth(min: 320, ideal: 360, max: 460)
            }
        }
        .confirmationDialog("Uninstall \(model.selectedApp?.name ?? "")?", isPresented: $confirming) {
            Button("Move to Trash", role: .destructive) { model.removeSelectedApp() }
        } message: {
            Text("\(model.detail.selection.count) items, \(Format.bytes(model.detail.selectedSize)). Lintless quits the app first if it is open. You can put everything back from the Trash.")
        }
    }

    private var sortedApps: [AppRow] { model.filteredApps.sorted(using: sortOrder) }
}

extension AppRow {
    var sizeSort: Int64 { size ?? 0 }
    var energySort: Double { energyPerDay ?? 0 }
    var lastOpenedSort: Date { lastOpened ?? .distantPast }
}

struct AppDetail: View {
    @Environment(AppModel.self) private var appModel
    let row: AppRow
    let update: AvailableUpdate?
    @Bindable var model: CleanModel
    let remove: () -> Void

    private var app: InstalledApp { row.app }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                FileIcon(path: app.path, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.title3.weight(.semibold))
                    Text(app.bundleID).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
            }
            .padding(16)

            Form {
                Section {
                    LabeledContent("Version") {
                        Text(app.version.isEmpty ? String(localized: "Unknown") : app.version).monospacedDigit()
                    }
                    LabeledContent("Update") {
                        if let update {
                            Button("Get \(update.latest)") {
                                appModel.updates.install(update)
                            }
                        } else {
                            Text(appModel.updates.checkedAt == nil ? String(localized: "Not checked yet") : String(localized: "Up to date"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Origin") { Text(row.source.detail).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
                    LabeledContent("Signed by") { Text(signedBy).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
                    LabeledContent("Location") {
                        Button(Format.path((app.path as NSString).deletingLastPathComponent)) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)])
                        }
                        .buttonStyle(.link)
                    }
                }
                Section("Usage") {
                    LabeledContent("App size") { Text(row.size.map(Format.bytes) ?? "").monospacedDigit() }
                    LabeledContent("Average energy impact") { Text(row.energyPerDay.map { Format.impact($0) } ?? String(localized: "No data")).monospacedDigit() }
                    LabeledContent("Data per day") { Text(row.dataPerDay.map { Format.bytes($0) } ?? String(localized: "No data")).monospacedDigit() }
                    LabeledContent("Last opened") { Text(row.lastOpened.map { Format.relative($0) } ?? String(localized: "Never")) }
                }
                Section {
                    if model.groups.isEmpty {
                        HStack { ProgressView().controlSize(.small); Text("Looking for related files…").foregroundStyle(.secondary) }
                    }
                    ForEach(model.groups.flatMap(\.items)) { item in
                        CleanRow(item: item, isOn: Binding(get: { model.isSelected(item) }, set: { model.setSelected($0, item) }))
                            .contextMenu { ItemMenu(path: item.path, canExclude: false) }
                    }
                } header: {
                    Text("What Uninstall Removes")
                } footer: {
                    Text("Uncheck anything you want to keep, like settings you may need if you reinstall.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.bytes(model.selectedSize)).font(.headline).monospacedDigit()
                    Text("\(model.selection.count) items selected").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Uninstall…", action: remove)
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selection.isEmpty || model.phase == .removing || !SafetyGuard.isAllowed(app.path))
                    .help(SafetyGuard.isAllowed(app.path) ? "" : String(localized: "This app is part of macOS and can't be removed."))
            }
            .padding(16)
        }
    }

    private var signedBy: String {
        switch SecurityScanner.signing(of: app.path).kind {
        case .apple: String(localized: "Apple")
        case .developer(let team): team.isEmpty ? String(localized: "Identified developer") : String(localized: "Identified developer (\(team))")
        case .adHoc: String(localized: "Signed locally")
        case .unsigned: String(localized: "Not signed")
        case .invalid: String(localized: "Broken signature")
        }
    }
}
