import AppKit
import LintlessCore
import Observation
import ServiceManagement
import SwiftUI

struct LaunchOwner {
    let name: String
    let appPath: String?
    let programMissing: Bool

    static func resolve(_ item: LaunchItem) -> LaunchOwner {
        let missing = !item.program.isEmpty && item.program.hasPrefix("/") && !FileScanner.exists(item.program)
        if let range = item.program.range(of: ".app/") {
            let appPath = String(item.program[..<range.lowerBound]) + ".app"
            if FileScanner.exists(appPath) {
                return LaunchOwner(name: ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension, appPath: appPath, programMissing: missing)
            }
        }
        var parts = item.label.split(separator: ".").map(String.init)
        if let first = parts.first, first.count == 10, first.allSatisfy({ $0.isUppercase || $0.isNumber }) { parts.removeFirst() }
        if parts.count >= 2 {
            for length in stride(from: parts.count, through: 2, by: -1) {
                let id = parts.prefix(length).joined(separator: ".")
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    return LaunchOwner(name: url.deletingPathExtension().lastPathComponent, appPath: url.path, programMissing: missing)
                }
            }
        }
        return LaunchOwner(name: readableName(parts: parts, fallback: item.label), appPath: nil, programMissing: missing)
    }

    static func readableName(parts: [String], fallback: String) -> String {
        guard parts.count >= 2 else { return fallback }
        let noise: Set<String> = ["com", "org", "net", "io", "app", "agent", "helper", "daemon", "plist", "xpcservice", "launcher", "service", "update", "updater"]
        let words = parts.dropFirst().filter { !noise.contains($0.lowercased()) }
        guard !words.isEmpty else { return fallback }
        return words.prefix(2).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

@Observable
final class LoginItemsModel {
    private(set) var items: [LaunchItem] = []
    private var systemItems: [BackgroundItem] = LoginItemsModel.savedItems() {
        didSet {
            openAtLogin = BackgroundItems.openAtLogin(systemItems)
            backgroundApps = BackgroundItems.backgroundApps(systemItems)
        }
    }
    private(set) var openAtLogin: [BackgroundItem] = []
    private(set) var backgroundApps: [BackgroundApp] = []
    private(set) var isReadingOpenAtLogin = false
    var hasReadOpenAtLogin: Bool { UserDefaults.standard.data(forKey: Self.itemsKey) != nil }

    private static let itemsKey = "systemBackgroundItems"

    init() {
        openAtLogin = BackgroundItems.openAtLogin(systemItems)
        backgroundApps = BackgroundItems.backgroundApps(systemItems)
    }

    private static func savedItems() -> [BackgroundItem] {
        guard let data = UserDefaults.standard.data(forKey: itemsKey) else { return [] }
        return (try? JSONDecoder().decode([BackgroundItem].self, from: data)) ?? []
    }

    func readOpenAtLogin() {
        guard !isReadingOpenAtLogin else { return }
        isReadingOpenAtLogin = true
        Task {
            let all = await BackgroundItems.list()
            isReadingOpenAtLogin = false
            guard !all.isEmpty else { return }
            systemItems = all
            if let data = try? JSONEncoder().encode(all) {
                UserDefaults.standard.set(data, forKey: Self.itemsKey)
            }
        }
    }
    private(set) var isLoading = false
    private(set) var error: String?

    func loadIfNeeded() { if items.isEmpty && !isLoading { load() } }

    func load() {
        isLoading = true
        Task {
            items = await LaunchItems.list()
            isLoading = false
        }
    }

    func trash(_ item: LaunchItem) {
        Task {
            _ = await LaunchItems.setEnabled(false, item: item)
            let report = await Remover.remove([CleanItem(path: item.path, size: 0)])
            CleanHistory.record(report, source: "loginItems")
            error = report.failures.first?.reason
            items = await LaunchItems.list()
        }
    }

    func setEnabled(_ enabled: Bool, _ item: LaunchItem) {
        Task {
            let result = await LaunchItems.setEnabled(enabled, item: item)
            error = result.succeeded ? nil : result.error
            items = await LaunchItems.list()
        }
    }
}

struct LoginItemsView: View {
    @Bindable var model: LoginItemsModel
    @State private var pendingTrash: LaunchItem?

    private var activeCount: Int {
        model.openAtLogin.count + model.items.filter { !$0.isDisabled && ($0.runsAtLoad || $0.keepsAlive) }.count
    }

    var body: some View {
        Group {
            if model.isLoading && model.items.isEmpty && model.openAtLogin.isEmpty {
                ScanningView()
            } else {
                Form {
                    Section {
                        SectionHeader(value: "\(activeCount)", caption: String(localized: "items start with your Mac"), padded: false)
                    }
                    if let error = model.error {
                        Section { Text(error).foregroundStyle(.red) }
                    }
                    Section {
                        if !model.hasReadOpenAtLogin {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("macOS keeps this list and the apps allowed in the background private. To read them, Lintless asks macOS once, and macOS asks for your password. Lintless only reads them and remembers them.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                Button(model.isReadingOpenAtLogin ? String(localized: "Reading…") : String(localized: "Show Apps That Open at Login")) { model.readOpenAtLogin() }
                                    .disabled(model.isReadingOpenAtLogin)
                            }
                            .padding(.vertical, 4)
                        } else if model.openAtLogin.isEmpty {
                            Text("No app opens by itself at login.").foregroundStyle(.secondary)
                        }
                        ForEach(model.openAtLogin) { item in
                            OpenAtLoginRow(item: item)
                        }
                    } header: {
                        Text("Open at Login")
                    } footer: {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Only you can change this list, in System Settings.")
                                .foregroundStyle(.secondary)
                            Spacer()
                            if model.hasReadOpenAtLogin {
                                Button("Read Again") { model.readOpenAtLogin() }
                                    .controlSize(.small)
                                    .disabled(model.isReadingOpenAtLogin)
                            }
                            Button("Open Login Items Settings…") { SMAppService.openSystemSettingsLoginItems() }
                                .controlSize(.small)
                        }
                    }
                    if model.hasReadOpenAtLogin {
                        Section {
                            if model.backgroundApps.isEmpty {
                                Text("No app runs in the background.").foregroundStyle(.secondary)
                            }
                            ForEach(model.backgroundApps) { app in
                                BackgroundAppRow(app: app)
                            }
                        } header: {
                            Text("Background App Activity")
                        } footer: {
                            HStack(alignment: .firstTextBaseline) {
                                Text("These apps can run in the background to sync or check for updates. Only you can allow or block them, in System Settings.")
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Open Login Items Settings…") { SMAppService.openSystemSettingsLoginItems() }
                                    .controlSize(.small)
                            }
                        }
                    }
                    Section {
                        ForEach(model.items) { item in
                            BackgroundRow(item: item, model: model) { pendingTrash = item }
                        }
                    } header: {
                        Text("Launch Agents")
                    } footer: {
                        Text("Turning an item off stops it from running. Nothing is deleted, and you can turn it back on here.")
                            .foregroundStyle(.secondary)
                    }
                }
                .formStyle(.grouped)
            }
        }
        .navigationTitle(SidebarItem.loginItems.title)
        .toolbar { RescanButton(isBusy: model.isLoading) { model.load() } }
        .onAppear { model.loadIfNeeded() }
        .confirmationDialog("Move this login item to the Trash?", isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } })) {
            Button("Move to Trash", role: .destructive) { if let item = pendingTrash { model.trash(item) } }
        } message: {
            Text("It stops running at login. You can put it back from the Trash.")
        }
    }
}

struct OpenAtLoginRow: View {
    let item: BackgroundItem

    private var exists: Bool { !item.url.isEmpty && FileScanner.exists(item.url) }

    var body: some View {
        HStack(spacing: 10) {
            if exists {
                FileIcon(path: item.url, size: 28)
            } else {
                Image(systemName: "app.dashed").font(.title2).frame(width: 28, height: 28).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text("Application").foregroundStyle(.secondary)
        }
        .contextMenu {
            if exists {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.url)]) }
            }
            Button("Open Login Items Settings…") { SMAppService.openSystemSettingsLoginItems() }
        }
    }

    private var subtitle: String {
        let developer = item.developer.trimmingCharacters(in: .whitespaces)
        if !developer.isEmpty, developer != "(null)" { return developer }
        return String(localized: "Unknown developer")
    }
}

struct BackgroundRow: View {
    @State private var confirmingOff = false
    let item: LaunchItem
    let model: LoginItemsModel
    let trash: () -> Void

    var body: some View {
        let owner = LaunchOwner.resolve(item)
        HStack(spacing: 10) {
            if let path = owner.appPath {
                FileIcon(path: path, size: 28)
            } else {
                Image(systemName: owner.programMissing ? "questionmark.app.dashed" : "gearshape.2")
                    .font(.title2).frame(width: 28, height: 28).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(owner.name)
                Text(caption(owner))
                    .font(.caption)
                    .foregroundStyle(owner.programMissing ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
            }
            Spacer()
            if owner.programMissing && item.isEditable {
                Button("Move to Trash…", action: trash).controlSize(.small)
            }
            Toggle("Allow \(owner.name) in the background", isOn: Binding(get: { !item.isDisabled }, set: { if $0 { model.setEnabled(true, item) } else { confirmingOff = true } }))
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(!item.isEditable)
        }
        .help("\(item.label)\n\(item.program)")
        .confirmationDialog(String(localized: "Turn off \(owner.name)?"), isPresented: $confirmingOff) {
            Button("Turn Off") { model.setEnabled(false, item) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It stops running in the background until you turn it back on here. Features that depend on it, like syncing or update checks, may stop working.")
        }
        .contextMenu {
            ItemMenu(path: item.path, canExclude: false)
            if item.isEditable {
                Divider()
                Button("Move to Trash…", role: .destructive, action: trash)
            }
        }
    }

    private func caption(_ owner: LaunchOwner) -> String {
        if owner.programMissing { return String(localized: "Its app was removed. This item can go.") }
        if !item.isEditable { return String(localized: "Installed for all users. Managed in System Settings.") }
        if item.isDisabled { return String(localized: "Turned off") }
        if item.keepsAlive { return String(localized: "Runs all the time") }
        if item.runsAtLoad { return String(localized: "Runs at login") }
        return String(localized: "Runs when an app needs it")
    }
}

struct BackgroundAppRow: View {
    let app: BackgroundApp

    private var isRunning: Bool {
        !app.bundleID.isEmpty && !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
    }

    private var iconPath: String? {
        if !app.url.isEmpty, FileScanner.exists(app.url) { return app.url }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)?.path
    }

    var body: some View {
        HStack(spacing: 10) {
            if let iconPath {
                FileIcon(path: iconPath, size: 28)
            } else {
                Image(systemName: "app.dashed").font(.title2).frame(width: 28, height: 28).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                status.font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(app.allowed ? String(localized: "Allowed") : String(localized: "Blocked"))
                .foregroundStyle(app.allowed ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
        }
        .contextMenu {
            if let iconPath {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: iconPath)]) }
            }
            Button("Open Login Items Settings…") { SMAppService.openSystemSettingsLoginItems() }
        }
    }

    @ViewBuilder
    private var status: some View {
        if isRunning && app.allowed {
            Label { Text("Running in background") } icon: { Circle().fill(.green).frame(width: 7, height: 7) }
        } else if let date = app.lastUse {
            Text("Last ran in background \(Format.relative(date))")
        } else {
            Text("Not running in background")
        }
    }
}
