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

    var body: some View {
        Group {
            if model.isLoading && model.items.isEmpty {
                ScanningView()
            } else {
                Table(model.items) {
                    TableColumn("Enabled") { item in
                        Toggle("Enabled", isOn: Binding(get: { !item.isDisabled }, set: { model.setEnabled($0, item) }))
                            .toggleStyle(.checkbox)
                            .labelsHidden()
                            .disabled(!item.isEditable)
                            .help(item.isEditable ? "" : String(localized: "Installed for all users. Change it from the app that installed it or in System Settings."))
                    }
                    .width(56)
                    TableColumn("App") { item in
                        let owner = LaunchOwner.resolve(item)
                        HStack(spacing: 8) {
                            if let path = owner.appPath {
                                FileIcon(path: path, size: 24)
                            } else {
                                Image(systemName: owner.programMissing ? "questionmark.app.dashed" : "gearshape.2")
                                    .frame(width: 24, height: 24).foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(owner.name).lineLimit(1)
                                Text(owner.programMissing ? String(localized: "Its program is gone. The app was probably uninstalled.") : item.label)
                                    .font(.caption)
                                    .foregroundStyle(owner.programMissing ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                                    .lineLimit(1).truncationMode(.middle)
                            }
                        }
                        .help("\(item.label)\n\(item.program)")
                        .contextMenu {
                            ItemMenu(path: item.path, canExclude: false)
                            if item.isEditable {
                                Divider()
                                Button("Move to Trash…", role: .destructive) { pendingTrash = item }
                            }
                        }
                    }
                    TableColumn("Runs") { item in Text(runs(item)).foregroundStyle(.secondary) }
                        .width(min: 90, ideal: 130)
                    TableColumn("Scope") { item in Text(scope(item)).foregroundStyle(.secondary) }
                        .width(min: 80, ideal: 110)
                    TableColumn("Status") { item in Text(status(item)).foregroundStyle(.secondary) }
                        .width(min: 70, ideal: 90)
                }
                .safeAreaInset(edge: .top) {
                    if let error = model.error {
                        Text(error).font(.callout).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }
                }
            }
        }
        .navigationTitle(SidebarItem.loginItems.title)
        .toolbar {
            ToolbarItem {
                Button("Login Items Settings…", systemImage: "gearshape") { SMAppService.openSystemSettingsLoginItems() }
                    .help("Open Login Items in System Settings")
            }
            ToolbarItem {
                Button("Reload", systemImage: "arrow.clockwise") { model.load() }.help("Reload")
            }
        }
        .onAppear { model.loadIfNeeded() }
        .confirmationDialog("Move this login item to the Trash?", isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } })) {
            Button("Move to Trash", role: .destructive) { if let item = pendingTrash { model.trash(item) } }
        } message: {
            Text("It stops running at login. You can put it back from the Trash.")
        }
    }

    private func runs(_ item: LaunchItem) -> String {
        if item.keepsAlive { return String(localized: "All the time") }
        if item.runsAtLoad { return String(localized: "At login") }
        return String(localized: "When needed")
    }

    private func scope(_ item: LaunchItem) -> String {
        switch item.scope {
        case .user: String(localized: "You")
        case .allUsers: String(localized: "All users")
        case .system: String(localized: "System")
        }
    }

    private func status(_ item: LaunchItem) -> String {
        if item.isDisabled { return String(localized: "Off") }
        return item.isLoaded ? String(localized: "Loaded") : String(localized: "Waiting")
    }
}
