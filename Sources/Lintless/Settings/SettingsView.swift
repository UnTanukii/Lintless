import AppKit
import LintlessCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Sections", systemImage: "sidebar.left") { SectionSettings() }
            Tab("Cleaning", systemImage: "trash") { CleaningSettings() }
            Tab("Activity", systemImage: "bolt") { ActivitySettings() }
            Tab("Updates", systemImage: "arrow.down.app") { UpdateSettings() }
            Tab("Permissions", systemImage: "hand.raised") { PermissionSettings() }
        }
        .frame(width: 560, height: 520)
    }
}

private struct SectionSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                ForEach(SidebarItem.allCases.filter { $0 != .overview }) { item in
                    Toggle(isOn: Binding(get: { model.isEnabled(item) }, set: { model.setEnabled($0, item) })) {
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                Text(item.summary).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: item.symbol).frame(width: 22)
                        }
                    }
                }
            } footer: {
                Text("A section you turn off leaves the sidebar and the overview, and runs nothing in the background.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var tipsReset = false
    @AppStorage(SharedSettings.reminderEnabled) private var reminderEnabled = true
    @AppStorage(SharedSettings.reminderIntervalDays) private var interval = 7
    @AppStorage(AppSettings.reminderThresholdKey) private var threshold = 2
    @AppStorage(AppSettings.checkSelfUpdateKey) private var checkSelfUpdate = true

    var body: some View {
        Form {
            Section {
                Toggle("Remind me to clean up", isOn: $reminderEnabled)
                Picker("Check every", selection: $interval) {
                    Text("Week").tag(7)
                    Text("2 weeks").tag(14)
                    Text("Month").tag(30)
                }
                .disabled(!reminderEnabled)
                Picker("Only when at least", selection: $threshold) {
                    ForEach([1, 2, 5, 10, 20], id: \.self) { Text("\($0) GB can be freed").tag($0) }
                }
                .disabled(!reminderEnabled)
            } footer: {
                Text("A small background agent checks your caches and build folders, then sends a notification. Nothing is removed without you. Turning this on asks macOS for permission to show notifications. Turn it off to scan only when you open Lintless.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Check GitHub for new versions of Lintless", isOn: $checkSelfUpdate)
                Button("Check Now") { model.checkForLintlessUpdate(userInitiated: true) }
            } footer: {
                Text("Once a day, Lintless reads the version number on GitHub. When the code there is newer, it offers to open the repository so you can build the new version.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Version") {
                    Text("\(AppSettings.appVersion) (\(AppSettings.appBuild))").monospacedDigit().textSelection(.enabled)
                }
                LabeledContent("Made by") {
                    HStack(spacing: 4) {
                        Link("tanukii", destination: URL(string: "https://untanukii.tech")!)
                        Text("and").foregroundStyle(.secondary)
                        Link("StevenTed", destination: URL(string: "https://github.com/StevenTedYT")!)
                    }
                }
                LabeledContent("Source code") {
                    Link("GitHub", destination: SelfUpdate.repository)
                }
                LabeledContent("License") {
                    Text("Free and open source, GPL-3.0").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button("Set Up Lintless…") {
                    model.showingSetup = true
                    NSApp.activate()
                }
                Button(tipsReset ? String(localized: "Tips Marked as New") : String(localized: "Mark All Tips as New")) {
                    Hints.resetAll()
                    model.seenTips = []
                    tipsReset = true
                }
                .disabled(tipsReset)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .onChange(of: reminderEnabled) { _, enabled in
            AgentService.syncRegistration()
            if enabled { Reminder.requestPermissionIfNeeded() }
        }
    }
}

private struct CleaningSettings: View {
    @AppStorage(AppSettings.downloadsAgeKey) private var downloadsAge = 90
    @AppStorage(AppSettings.inactivityKey) private var inactivity = 90
    @AppStorage(AppSettings.largeFileKey) private var largeFile = 500
    @AppStorage(AppSettings.duplicateKey) private var duplicate = 1
    @State private var roots = AppSettings.projectRoots
    @State private var excluded = AppSettings.excludedPaths

    var body: some View {
        Form {
            Section {
                Picker("Old downloads", selection: $downloadsAge) {
                    ForEach([30, 60, 90, 180, 365], id: \.self) { Text("Untouched for \($0) days").tag($0) }
                }
                Picker("Inactive projects", selection: $inactivity) {
                    ForEach([30, 60, 90, 180, 365], id: \.self) { Text("No change for \($0) days").tag($0) }
                }
                Picker("Large files", selection: $largeFile) {
                    ForEach([100, 250, 500, 1000, 5000], id: \.self) { Text(Format.bytes(Int64($0) * 1_000_000)).tag($0) }
                }
                Picker("Duplicates bigger than", selection: $duplicate) {
                    ForEach([1, 10, 100], id: \.self) { Text(Format.bytes(Int64($0) * 1_000_000)).tag($0) }
                }
            }
            PathListSection(
                title: String(localized: "Project folders"),
                footer: String(localized: "Where Lintless looks for node_modules, .build and other project folders. Empty means common folders like ~/Development and ~/Projects."),
                paths: $roots, key: AppSettings.projectRootsKey
            )
            PathListSection(
                title: String(localized: "Never scan"),
                footer: String(localized: "Files and folders Lintless skips everywhere."),
                paths: $excluded, key: AppSettings.excludedPathsKey
            )
        }
        .formStyle(.grouped)
    }
}

struct PathListSection: View {
    let title: String
    let footer: String
    @Binding var paths: [String]
    let key: String
    @State private var selection: String?

    var body: some View {
        Section {
            List(paths, id: \.self, selection: $selection) { path in
                Label(Format.path(path), systemImage: "folder").lineLimit(1).truncationMode(.middle)
            }
            .frame(minHeight: 72, maxHeight: 120)
            HStack(spacing: 0) {
                Button("Add Folder", systemImage: "plus") { add() }
                    .labelStyle(.iconOnly)
                Button("Remove", systemImage: "minus") {
                    paths.removeAll { $0 == selection }
                    save()
                }
                .labelStyle(.iconOnly)
                .disabled(selection == nil)
                Spacer()
            }
            .buttonStyle(.borderless)
        } header: {
            Text(title)
        } footer: {
            Text(footer).foregroundStyle(.secondary)
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = key == AppSettings.excludedPathsKey
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: FileScanner.home)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !paths.contains(url.path) { paths.append(url.path) }
        save()
    }

    private func save() { UserDefaults.standard.set(paths, forKey: key) }
}

private struct ActivitySettings: View {
    @AppStorage(SharedSettings.historyEnabled) private var historyEnabled = true
    @AppStorage(SharedSettings.sampleMinutes) private var sampleMinutes = 5
    @AppStorage(SharedSettings.retentionDays) private var retention = 7
    @State private var status = AgentService.status
    @State private var confirmingClear = false

    var body: some View {
        Form {
            Section {
                Toggle("Keep energy, memory and network history", isOn: $historyEnabled)
                Picker("Measure every", selection: $sampleMinutes) {
                    ForEach([5, 10, 15, 30], id: \.self) { Text("\($0) minutes").tag($0) }
                }
                .disabled(!historyEnabled)
                Picker("Keep history for", selection: $retention) {
                    Text("1 day").tag(1)
                    ForEach([3, 7, 14, 30], id: \.self) { Text("\($0) days").tag($0) }
                }
                .disabled(!historyEnabled)
            } footer: {
                Text("The agent runs for a fraction of a second at each measure, then quits. It reads only your own apps and keeps the data on this Mac.")
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Background agent") {
                    Text(statusText).foregroundStyle(.secondary)
                }
                if status == .requiresApproval {
                    Button("Allow in Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
                Button("Clear History…", role: .destructive) { confirmingClear = true }
            }
        }
        .formStyle(.grouped)
        .onChange(of: historyEnabled) {
            AgentService.syncRegistration()
            status = AgentService.status
        }
        .onAppear { status = AgentService.status }
        .confirmationDialog("Clear the energy, memory and network history?", isPresented: $confirmingClear) {
            Button("Clear History", role: .destructive) { AgentService.clearHistory() }
        } message: {
            Text("This can't be undone.")
        }
    }

    private var statusText: String {
        switch status {
        case .enabled: String(localized: "Running")
        case .requiresApproval: String(localized: "Waiting for your approval")
        case .notRegistered: String(localized: "Off")
        case .notFound: String(localized: "Not found in the app")
        @unknown default: String(localized: "Unknown")
        }
    }
}

private struct UpdateSettings: View {
    @AppStorage(AppSettings.refreshBrewKey) private var refreshBrew = true
    @AppStorage(AppSettings.checkSparkleKey) private var checkSparkle = true
    @AppStorage(AppSettings.checkAppStoreKey) private var checkAppStore = true

    var body: some View {
        Form {
            Section {
                ForEach(PackageManager.allCases, id: \.self) { manager in
                    PackageManagerToggle(manager: manager)
                }
                Toggle("Refresh Homebrew before checking", isOn: $refreshBrew)
                    .disabled(!PackageManager.homebrew.isInstalled)
            } header: {
                Text("Package Managers")
            } footer: {
                Text("Lintless only uses the tools installed on this Mac. The others stay off until you install them.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Check App Store apps", isOn: $checkAppStore)
                Toggle("Check apps that update themselves", isOn: $checkSparkle)
            } footer: {
                Text("App Store versions come from Apple's public catalog. Apps that update themselves are checked through the update feed they declare. One request per app, nothing about you is sent.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct PackageManagerToggle: View {
    let manager: PackageManager
    @AppStorage private var enabled: Bool

    init(manager: PackageManager) {
        self.manager = manager
        _enabled = AppStorage(wrappedValue: true, AppSettings.checkKey(manager))
    }

    var body: some View {
        let installed = manager.isInstalled
        Toggle(isOn: Binding(get: { installed && enabled }, set: { enabled = $0 })) {
            Text("Check \(manager.name) packages")
            Text(installed ? String(localized: "Installed") : String(localized: "Not installed on this Mac"))
        }
        .disabled(!installed)
    }
}

private struct PermissionSettings: View {
    @State private var fullDiskAccess = Permissions.hasFullDiskAccess

    var body: some View {
        Form {
            Section {
                LabeledContent("Full Disk Access") {
                    Text(fullDiskAccess ? String(localized: "Allowed") : String(localized: "Not allowed"))
                        .foregroundStyle(fullDiskAccess ? .green : .secondary)
                }
                Button("Open Privacy Settings…") { Permissions.openFullDiskAccess() }
            } footer: {
                Text("Without it, Lintless can't read Mail attachments, some app containers and a few caches, and macOS may ask before Lintless reads Desktop, Documents or Downloads. Everything else works.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            fullDiskAccess = Permissions.hasFullDiskAccess
        }
    }
}

enum Permissions {
    static var hasFullDiskAccess: Bool {
        let fd = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    static func openFullDiskAccess() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}
