import AppKit
import LintlessCore
import Observation
import SwiftUI

nonisolated struct AvailableUpdate: Identifiable, Hashable, Sendable, Codable {
    var runsCommand: Bool {
        switch source {
        case .formula, .cask, .package: true
        case .appStore: MacAppStore.mas != nil
        default: false
        }
    }

    enum Source: Hashable, Codable { case system, formula, cask, appStore(id: String), sparkle, package(PackageManager) }

    let id: String
    let name: String
    let installed: String
    let latest: String
    let source: Source
    let appPath: String?
    var package: OutdatedPackage?
    var packageUpdate: PackageUpdate?
}

@Observable
final class UpdatesModel {
    private(set) var updates: [AvailableUpdate] = []
    private(set) var isChecking = false
    private(set) var status = ""
    private(set) var checkedAt: Date?
    private(set) var running: Set<String> = []
    private(set) var errors: [String: String] = [:]

    var count: Int { updates.count }

    private struct Saved: Codable { var format = 3; let date: Date; let updates: [AvailableUpdate] }

    private static var cacheURL: URL {
        URL(fileURLWithPath: FileScanner.home).appendingPathComponent("Library/Application Support/Lintless/Scans/updates.json")
    }

    init() {
        if let data = try? Data(contentsOf: Self.cacheURL), let saved = try? JSONDecoder().decode(Saved.self, from: data),
           saved.format == 3, Date().timeIntervalSince(saved.date) < 3 * 86_400 {
            updates = saved.updates
            checkedAt = saved.date
        }
    }

    private func persist() {
        guard let checkedAt else { return }
        let saved = Saved(date: checkedAt, updates: updates)
        try? FileManager.default.createDirectory(at: Self.cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: Self.cacheURL, options: .atomic)
    }

    func checkIfNeeded() { if checkedAt == nil && !isChecking { check() } }

    func check() {
        guard !isChecking else { return }
        isChecking = true
        errors = [:]
        Task {
            var found: [AvailableUpdate] = []
            let apps = await AppInventory.installedApps()
            let byName = Dictionary(apps.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })

            status = String(localized: "Checking macOS…")
            let current = ProcessInfo.processInfo.operatingSystemVersion
            let macOSVersion = "\(current.majorVersion).\(current.minorVersion)" + (current.patchVersion > 0 ? ".\(current.patchVersion)" : "")
            found += await SystemUpdates.available().map { update in
                AvailableUpdate(id: "system:\(update.label)", name: update.title, installed: update.isMacOS ? macOSVersion : "",
                                latest: update.version, source: .system, appPath: nil)
            }

            if Homebrew.isInstalled && AppSettings.checks(.homebrew) {
                if AppSettings.refreshHomebrew {
                    status = String(localized: "Refreshing Homebrew…")
                    _ = await Homebrew.update()
                }
                status = String(localized: "Checking Homebrew…")
                found += await Homebrew.outdated().filter { !$0.pinned }.map { package in
                    let app = package.isCask ? byName[package.name.replacingOccurrences(of: "-", with: " ")] : nil
                    return AvailableUpdate(id: package.id, name: app?.name ?? package.name, installed: Self.clean(package.installed), latest: Self.clean(package.latest),
                                           source: package.isCask ? .cask : .formula, appPath: app?.path, package: package)
                }
            }

            let others = PackageManager.installed.filter { $0 != .homebrew && AppSettings.checks($0) }
            if !others.isEmpty {
                status = String(localized: "Checking \(ListFormatter.localizedString(byJoining: others.map(\.name)))…")
                let results = await others.concurrentMap(width: 4) { await PackageUpdates.outdated($0) }
                found += results.flatMap { $0 }.map { update in
                    AvailableUpdate(id: "\(update.manager.rawValue):\(update.name)", name: update.name, installed: update.installed,
                                    latest: update.latest, source: .package(update.manager), appPath: nil, packageUpdate: update)
                }
            }

            if AppSettings.checkAppStore {
                status = String(localized: "Checking the App Store…")
                let country = Locale.current.region?.identifier.lowercased() ?? "us"
                found += await MacAppStore.lookupUpdates(apps, country: country).map { release in
                    AvailableUpdate(id: "mas:\(release.trackID)", name: release.app.name, installed: release.app.version, latest: release.version,
                                    source: .appStore(id: String(release.trackID)), appPath: release.app.path)
                }
            }

            if AppSettings.checkSparkle {
                status = String(localized: "Checking apps that update themselves…")
                let covered = Set(found.compactMap(\.appPath))
                let candidates = apps.filter { $0.feedURL != nil && !$0.fromAppStore && !covered.contains($0.path) }
                let results = await candidates.concurrentMap(width: 8) { app in (app, await Sparkle.update(for: app)) }
                found += results.compactMap { app, release in
                    release.map {
                        AvailableUpdate(id: "sparkle:\(app.bundleID)", name: app.name, installed: app.version, latest: $0.displayVersion, source: .sparkle, appPath: app.path)
                    }
                }
            }

            updates = found
            checkedAt = Date()
            isChecking = false
            status = ""
            persist()
        }
    }

    nonisolated static func clean(_ version: String) -> String {
        String(version.split(separator: ",").first ?? Substring(version))
    }

    static func openSoftwareUpdate() {
        for string in ["x-apple.systempreferences:com.apple.Software-Update-Settings.extension",
                       "x-apple.systempreferences:com.apple.preferences.softwareupdate"] {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }

    func install(_ update: AvailableUpdate) {
        switch update.source {
        case .system:
            Self.openSoftwareUpdate()
        case .formula, .cask:
            guard let package = update.package else { return }
            run(update) { await Homebrew.upgrade(package) }
        case .appStore(let id):
            if MacAppStore.mas != nil {
                run(update) { await MacAppStore.upgrade(id) }
            } else {
                NSWorkspace.shared.open(URL(string: "macappstore://apps.apple.com/app/id\(id)")!)
            }
        case .sparkle:
            if let path = update.appPath { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        case .package:
            guard let package = update.packageUpdate else { return }
            run(update) { await PackageUpdates.upgrade(package) }
        }
    }

    private func run(_ update: AvailableUpdate, _ action: @escaping () async -> ShellResult) {
        running.insert(update.id)
        Task {
            let result = await action()
            running.remove(update.id)
            if result.succeeded {
                updates.removeAll { $0.id == update.id }
                persist()
            } else {
                errors[update.id] = result.error.split(separator: "\n").last.map(String.init) ?? String(localized: "The update failed.")
            }
        }
    }
}

struct UpdatesView: View {
    @State private var pendingUpdate: AvailableUpdate?
    @Bindable var model: UpdatesModel

    var body: some View {
        Group {
            if model.isChecking && model.updates.isEmpty {
                ScanningView(message: model.status)
            } else if model.checkedAt == nil {
                ScanPrompt(symbol: SidebarItem.updates.symbol, title: SidebarItem.updates.title,
                           message: PackageCopy.updatesPrompt,
                           accessNote: String(localized: "Asks Apple's public catalog and the update feed each app declares. Nothing about you is sent.")) { model.check() }
            } else if model.updates.isEmpty {
                ContentUnavailableView {
                    Label("Everything Is Up to Date", systemImage: "checkmark.circle")
                } description: {
                    Text("Checked \(Format.relative(model.checkedAt)).")
                } actions: {
                    Button("Scan Again") { model.check() }
                }
            } else {
                list
            }
        }
        .navigationTitle(SidebarItem.updates.title)
        .toolbar {
            RescanButton(isBusy: model.isChecking) { model.check() }
        }
        .onAppear { model.checkIfNeeded() }
    }

    private var list: some View {
        Form {
            Section {
                SectionHeader(value: "\(model.updates.count)", caption: String(localized: "updates available"),
                              detail: model.checkedAt.map { String(localized: "Scanned \(Format.relative($0))") }, padded: false)
            }
            section(String(localized: "macOS"),
                    footer: String(localized: "System updates install from System Settings › General › Software Update. Save your work first, a macOS update restarts the Mac."),
                    model.updates.filter { $0.source == .system })
            section(String(localized: "Homebrew"),
                    footer: String(localized: "Update runs brew upgrade for that package only. Apps installed with Homebrew quit while they update."),
                    model.updates.filter { $0.source == .formula || $0.source == .cask })
            ForEach(PackageManager.allCases.filter { $0 != .homebrew }, id: \.self) { manager in
                section(manager.name, footer: Self.footer(for: manager), model.updates.filter { $0.source == .package(manager) })
            }
            section(String(localized: "App Store"),
                    footer: MacAppStore.mas == nil
                        ? String(localized: "Open in App Store shows the app's page, where you can update it.")
                        : String(localized: "Update installs it through the App Store, signed in with your Apple Account."),
                    model.updates.filter { if case .appStore = $0.source { true } else { false } })
            section(String(localized: "Apps That Update Themselves"),
                    footer: String(localized: "These apps download their own updates. Open the app, then choose Check for Updates in its menu."),
                    model.updates.filter { $0.source == .sparkle })
        }
        .formStyle(.grouped)
        .confirmationDialog(String(localized: "Update \(pendingUpdate?.name ?? "")?"), isPresented: Binding(get: { pendingUpdate != nil }, set: { if !$0 { pendingUpdate = nil } })) {
            Button("Update") { if let update = pendingUpdate { model.install(update) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(pendingUpdate.map(Self.confirmationMessage) ?? "")
        }
    }

    static func confirmationMessage(_ update: AvailableUpdate) -> String {
        switch update.source {
        case .package(.macports): String(localized: "MacPorts installs for all users, so macOS asks for your password.")
        case .package(let manager): String(localized: "Runs \(manager.name) to install version \(update.latest).")
        default: String(localized: "If the app is open, it quits during the update. Save your work in it first.")
        }
    }

    static func footer(for manager: PackageManager) -> String {
        switch manager {
        case .macports: String(localized: "Update runs port upgrade for that port. macOS asks for your password because MacPorts installs for all users.")
        case .nix: String(localized: "Update runs nix-env -u for that package in your profile.")
        case .npm: String(localized: "Packages installed with npm install -g. Update installs the latest version.")
        case .pnpm: String(localized: "Packages installed with pnpm add -g. Update installs the latest version.")
        case .pipx: String(localized: "Python tools installed with pipx. Versions come from PyPI. Update runs pipx upgrade.")
        case .cargo: String(localized: "Rust tools installed with cargo install. Versions come from crates.io. Update builds the new version, which can take a few minutes.")
        case .homebrew: ""
        }
    }

    @ViewBuilder
    private func section(_ title: String, footer: String, _ items: [AvailableUpdate]) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { update in
                    UpdateRow(update: update, isRunning: model.running.contains(update.id), error: model.errors[update.id]) {
                        if update.runsCommand { pendingUpdate = update } else { model.install(update) }
                    }
                }
            } header: {
                Text(title)
            } footer: {
                Text(footer).foregroundStyle(.secondary)
            }
        }
    }
}

struct UpdateRow: View {
    let update: AvailableUpdate
    let isRunning: Bool
    let error: String?
    let action: () -> Void

    private var buttonTitle: String {
        switch update.source {
        case .system: String(localized: "Open Software Update")
        case .sparkle: String(localized: "Open App")
        case .appStore: MacAppStore.mas == nil ? String(localized: "Open in App Store") : String(localized: "Update")
        default: String(localized: "Update")
        }
    }

    private var helpText: String {
        switch update.source {
        case .system: String(localized: "Opens Software Update in System Settings.")
        case .sparkle: String(localized: "This app updates itself. Open it and use its Check for Updates command.")
        case .appStore: String(localized: "Updates from the App Store.")
        case .package(let manager): String(localized: "Updates this package with \(manager.name).")
        default: String(localized: "Runs brew upgrade for this package.")
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            if let path = update.appPath {
                FileIcon(path: path, size: 28)
            } else if update.source == .system {
                Image(systemName: update.name.hasPrefix("macOS") ? "apple.logo" : "gearshape")
                    .font(.title3).frame(width: 28, height: 28).foregroundStyle(.secondary)
            } else {
                Image(systemName: "terminal").frame(width: 28, height: 28).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(update.name)
                    if let package = update.package, package.name.lowercased() != update.name.lowercased() {
                        Text(package.name).font(.caption).foregroundStyle(.tertiary)
                    }
                }
                HStack(spacing: 4) {
                    if !update.installed.isEmpty {
                        Text(update.installed).foregroundStyle(.secondary)
                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.tertiary).accessibilityLabel(Text("to"))
                    }
                    Text(update.latest).foregroundStyle(.tint)
                }
                .font(.caption)
                .monospacedDigit()
                .lineLimit(1)
                if let error {
                    Text(error).font(.caption).foregroundStyle(.red).lineLimit(2)
                }
            }
            Spacer()
            if isRunning {
                ProgressView().controlSize(.small)
            } else {
                Button(buttonTitle, action: action)
                    .help(helpText)
            }
        }
        .padding(.vertical, 2)
    }
}

