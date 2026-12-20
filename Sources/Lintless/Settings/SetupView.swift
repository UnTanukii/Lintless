import AppKit
import LintlessCore
import SwiftUI

extension SidebarItem {
    var summary: String {
        switch self {
        case .overview: String(localized: "A recap of your Mac and what to improve.")
        case .junk: String(localized: "Caches, logs, crash reports and old downloads.")
        case .developer: String(localized: "node_modules, build folders, package caches, Xcode and Homebrew leftovers.")
        case .largeFiles: String(localized: "The biggest files in your home folder.")
        case .duplicates: String(localized: "Identical copies of the same file.")
        case .uninstaller: String(localized: "Every installed app with its size, origin, updates and energy. Uninstall without leftovers.")
        case .updates: String(localized: "Homebrew, App Store and self-updating apps.")
        case .loginItems: String(localized: "What starts with your Mac.")
        case .battery: String(localized: "Health, charging settings and advice.")
        case .energy: String(localized: "Apps that use the most battery.")
        case .network: String(localized: "Apps that use the most data.")
        case .diskMap: String(localized: "A map of what takes space.")
        case .security: String(localized: "Signs of miners and programs hiding as macOS.")
        case .memory: String(localized: "RAM, swap, the apps that use the most memory and how long since the last restart.")
        }
    }
}

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0
    @AppStorage(SharedSettings.reminderEnabled) private var reminderEnabled = true
    @AppStorage(SharedSettings.reminderIntervalDays) private var interval = 7
    @AppStorage(SharedSettings.historyEnabled) private var historyEnabled = true
    @AppStorage(AppSettings.checkAppStoreKey) private var checkAppStore = true
    @AppStorage(AppSettings.checkSparkleKey) private var checkSparkle = true
    @State private var scans: Set<SidebarItem> = [.junk, .developer, .updates, .security]
    @State private var fullDiskAccess = Permissions.hasFullDiskAccess

    private let stepCount = 7
    @State private var excluded = AppSettings.excludedPaths

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Group {
                    switch step {
                    case 0: welcome
                    case 1: guide
                    case 2: sections
                    case 3: habits
                    case 4: exclusions
                    case 5: permissions
                    default: firstScan
                    }
                }
                .padding(28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button("Not Now") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Text("Step \(step + 1) of \(stepCount)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Spacer()
                if step > 0 { Button("Back") { withAnimation(.snappy) { step -= 1 } } }
                Button(step == stepCount - 1 ? String(localized: "Finish") : String(localized: "Continue")) {
                    if step == stepCount - 1 { finish() } else { withAnimation(.snappy) { step += 1 } }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 600, height: 560)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            fullDiskAccess = Permissions.hasFullDiskAccess
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72).accessibilityHidden(true)
            Text("Welcome to Lintless").font(.largeTitle.weight(.semibold))
            Text("Lintless shows what takes space, what drains the battery and what needs an update. A few choices now and it fits the way you use your Mac.")
                .font(.title3).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 14) {
                Promise(symbol: "hand.raised", title: String(localized: "Nothing is removed without you"), detail: String(localized: "Every cleanup shows what it will remove and waits for your click."))
                Promise(symbol: "trash", title: String(localized: "The Trash comes first"), detail: String(localized: "Files go to the Trash, so you can put them back until you empty it."))
                Promise(symbol: "lock.shield", title: String(localized: "Important folders are protected"), detail: String(localized: "System folders, your documents, photos, keychains, mail and projects with history are never removed."))
                Promise(symbol: "heart", title: String(localized: "Free and open source"), detail: String(localized: "No subscription, no account, no ads. The code is public on GitHub under the GPL-3.0 license."))
            }
            HStack(spacing: 6) {
                Link("github.com/UnTanukii/Lintless", destination: SelfUpdate.repository)
                Text("Version \(AppSettings.appVersion)").foregroundStyle(.secondary)
            }
            .font(.callout)
        }
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("How Lintless Works").font(.title.weight(.semibold))
            Text("The sidebar groups everything in four places. Start with the Overview: it sums up your Mac and lists what deserves a look.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 14) {
                Promise(symbol: "trash", title: SidebarItem.Group.clean.title,
                        detail: String(localized: "Caches, build folders, large files and duplicates. Pick what goes, then Move to Trash."))
                Promise(symbol: "square.grid.2x2", title: SidebarItem.Group.apps.title,
                        detail: String(localized: "Every app with its size, origin and use, updates, and what starts with your Mac."))
                Promise(symbol: "waveform.path.ecg", title: SidebarItem.Group.activity.title,
                        detail: String(localized: "Battery health, the apps that use the most energy, memory and data, and anything that looks suspicious."))
                Promise(symbol: "internaldrive", title: SidebarItem.Group.storage.title,
                        detail: String(localized: "A map of your folders by size, to find what fills the disk."))
            }
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "lightbulb.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Advice in every section").font(.headline)
                    Text("Click the lightbulb at the top left of a section for tips on using it well. It lights up when there is a tip you haven't read. Recommendations in the Overview point to what matters most right now.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var volumes: [URL] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsRootFileSystemKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.volumeIsRootFileSystemKey]).volumeIsRootFileSystem) != true }
    }

    private var exclusions: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Folders and Disks to Skip").font(.title.weight(.semibold))
            Text("Lintless looks in your home folder. Add anything it should never scan or suggest removing, like a folder of archives or a backup disk.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                PathListSection(
                    title: String(localized: "Never scan"),
                    footer: String(localized: "Click + to add a folder, a file or a disk. You can change this later in Settings › Cleaning."),
                    paths: $excluded, key: AppSettings.excludedPathsKey
                )
                if !volumes.isEmpty {
                    Section {
                        ForEach(volumes, id: \.path) { volume in
                            Toggle(isOn: Binding(
                                get: { excluded.contains(volume.path) },
                                set: { skip in
                                    if skip { if !excluded.contains(volume.path) { excluded.append(volume.path) } } else { excluded.removeAll { $0 == volume.path } }
                                    UserDefaults.standard.set(excluded, forKey: AppSettings.excludedPathsKey)
                                }
                            )) {
                                Label {
                                    Text((try? volume.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? volume.lastPathComponent)
                                } icon: {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: volume.path)).resizable().frame(width: 20, height: 20)
                                }
                            }
                        }
                    } header: {
                        Text("Skip these disks")
                    } footer: {
                        Text("Other disks connected to this Mac. Turn one on to keep Lintless away from it, in the Disk Map too.").foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .frame(minHeight: 300)
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Choose What You Need").font(.title.weight(.semibold))
            Text("Turned off sections disappear from the sidebar. You can change this later in Settings.")
                .foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(SidebarItem.allCases.filter { $0 != .overview }) { item in
                    Toggle(isOn: Binding(get: { model.isEnabled(item) }, set: { model.setEnabled($0, item) })) {
                        HStack(spacing: 10) {
                            Image(systemName: item.symbol).frame(width: 22).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                Text(item.summary).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 12)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    .padding(.vertical, 6)
                    Divider()
                }
            }
        }
    }

    private var habits: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Keep It Tidy Over Time").font(.title.weight(.semibold))
            Form {
                Section {
                    Toggle("Remind me to clean up", isOn: $reminderEnabled)
                    Picker("Check every", selection: $interval) {
                        Text("Week").tag(7)
                        Text("2 weeks").tag(14)
                        Text("Month").tag(30)
                    }
                    .disabled(!reminderEnabled)
                } footer: {
                    Text("A notification when caches and build folders grow past the size set in Settings.").foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Keep energy, memory and network history", isOn: $historyEnabled)
                } footer: {
                    Text("A small agent takes a measure every 5 minutes, in a fraction of a second, so Energy, Memory and Network can show the past days and each app's averages. macOS will tell you that Lintless added a background item.").foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Check App Store apps", isOn: $checkAppStore)
                    Toggle("Check apps that update themselves", isOn: $checkSparkle)
                } footer: {
                    Text("Asks Apple's catalog and each app's own update feed. Nothing about you is sent.").foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 340)
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Permissions").font(.title.weight(.semibold))
            Text("Lintless works without them. They let it see a few more places and tell you when it's time to clean.")
                .foregroundStyle(.secondary)
            PermissionRow(symbol: "externaldrive", title: String(localized: "Full Disk Access"),
                          detail: String(localized: "Lets Lintless measure Mail attachments and app containers. Optional."),
                          granted: fullDiskAccess, action: Permissions.openFullDiskAccess)
            PermissionRow(symbol: "bell", title: String(localized: "Notifications"),
                          detail: String(localized: "Used only for the cleanup reminder."),
                          granted: nil) { Reminder.requestPermissionIfNeeded() }
        }
    }

    private var firstScan: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("First Scan").font(.title.weight(.semibold))
            Text("Pick what Lintless looks at now. Scans only read, they never remove anything.")
                .foregroundStyle(.secondary)
            ForEach([SidebarItem.junk, .developer, .updates, .security, .largeFiles, .duplicates].filter(model.isEnabled)) { item in
                Toggle(isOn: Binding(get: { scans.contains(item) }, set: { if $0 { scans.insert(item) } else { scans.remove(item) } })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                        Text(item == .duplicates || item == .largeFiles ? String(localized: "Reads your whole home folder, can take a few minutes.") : item.summary)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: AppSettings.setupDoneKey)
        AgentService.syncRegistration()
        if reminderEnabled { Reminder.requestPermissionIfNeeded() }
        for item in scans where model.isEnabled(item) {
            switch item {
            case .junk: model.junk.scan()
            case .developer: model.developer.scan()
            case .largeFiles: model.largeFiles.scan()
            case .duplicates: model.duplicates.scan()
            case .updates: model.updates.check()
            case .security: model.security.scan()
            default: break
            }
        }
        model.section = .overview
        dismiss()
    }
}

private struct Promise: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.tint).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct PermissionRow: View {
    let symbol: String
    let title: String
    let detail: String
    let granted: Bool?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(.secondary).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if granted == true {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button(granted == nil ? String(localized: "Allow…") : String(localized: "Open Settings…"), action: action)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
