import LintlessCore
import QuickLook
import SwiftUI

enum QuickLook {
    static func show(_ url: URL) { AppModel.shared.quickLookURL = url }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SidebarItem? = .overview
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $selection) {
                NavigationLink(value: SidebarItem.overview) {
                    Label(SidebarItem.overview.title, systemImage: SidebarItem.overview.symbol)
                }
                ForEach(enabledGroups, id: \.self) { group in
                    Section(group.title) {
                        ForEach(group.items.filter { model.isEnabled($0) }) { item in
                            NavigationLink(value: item) {
                                Label(item.title, systemImage: item.symbol)
                                    .badge(badge(for: item))
                            }
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        TipButton(item: model.section ?? .overview, model: model)
                    }
                }
        }
        .onChange(of: model.showingSetup) { _, show in
            guard show else { return }
            openWindow(id: "setup")
            model.showingSetup = false
        }
        .task {
            if !UserDefaults.standard.bool(forKey: AppSettings.setupDoneKey) && !AppDelegate.isReminderLaunch {
                try? await Task.sleep(for: .milliseconds(400))
                model.showingSetup = true
            }
            try? await Task.sleep(for: .seconds(1))
            if model.isEnabled(.uninstaller) { model.uninstaller.loadIfNeeded() }
            if model.isEnabled(.loginItems) { model.loginItems.loadIfNeeded() }
        }
        .quickLookPreview($model.quickLookURL)
        .alert(model.lintlessUpdate.map { String(localized: "Lintless \($0.version) is available") } ?? String(localized: "Lintless is up to date"),
               isPresented: $model.showingUpdateAlert) {
            if let release = model.lintlessUpdate {
                Button("Open GitHub") { NSWorkspace.shared.open(release.url) }
                Button("Later", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: {
            if model.lintlessUpdate != nil {
                Text("You have version \(AppSettings.appVersion). To update, get the latest code from GitHub and build it again with make run, as described in the README.")
            } else {
                Text("You have the latest version, \(AppSettings.appVersion).")
            }
        }
        .onChange(of: selection) { _, new in
            if let new, new != model.section { model.section = new }
        }
        .onChange(of: model.section) { model.showingTip = false }
        .onChange(of: model.section) { _, new in
            if new != selection { selection = new }
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch model.section ?? .overview {
        case .overview: OverviewView()
        case .junk:
            CleanModuleView(model: model.junk, title: SidebarItem.junk.title,
                            prompt: String(localized: "Finds caches, logs, crash reports and old downloads in your user folder. Everything you remove goes to the Trash."))
        case .developer:
            CleanModuleView(model: model.developer, title: SidebarItem.developer.title,
                            prompt: String(localized: "Finds node_modules and build folders of inactive projects, package manager caches, Xcode data and unused Homebrew formulae."))
        case .largeFiles:
            CleanModuleView(model: model.largeFiles, title: SidebarItem.largeFiles.title,
                            prompt: String(localized: "Lists the biggest files in your home folder, outside Library. Nothing is selected until you choose."),
                            selectMenu: false, content: { AnyView(LargeFilesList(model: $0)) })
        case .duplicates:
            CleanModuleView(model: model.duplicates, title: SidebarItem.duplicates.title,
                            prompt: String(localized: "Compares files by content to find identical copies in your home folder. The oldest copy of each set is kept."),
                            content: { AnyView(DuplicatesBrowser(model: $0)) })
        case .uninstaller: UninstallerView(model: model.uninstaller)
        case .updates: UpdatesView(model: model.updates)
        case .loginItems: LoginItemsView(model: model.loginItems)
        case .battery: BatteryView()
        case .energy: ActivityView(model: model.activity, metric: .energy)
        case .network: ActivityView(model: model.activity, metric: .network)
        case .diskMap: DiskMapView(model: model.diskMap)
        case .security: SecurityView(model: model.security)
        case .memory: MemoryView(model: model.memory)
        }
    }

    private var enabledGroups: [SidebarItem.Group] {
        SidebarItem.Group.allCases.filter { group in group.items.contains { model.isEnabled($0) } }
    }

    private func badge(for item: SidebarItem) -> Int {
        switch item {
        case .updates: model.updates.count
        default: 0
        }
    }
}
