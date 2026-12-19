import AppKit
import LintlessCore
import SwiftUI
import UserNotifications

@main
struct LintlessApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared

    var body: some Scene {
        Window("Lintless", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 880, minHeight: 560)
        }
        .defaultSize(width: 1080, height: 700)
        .commands { LintlessCommands(model: model) }

        Window("Set Up Lintless", id: "setup") {
            SetupView()
                .environment(model)
        }
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .defaultPosition(.center)
        .restorationBehavior(.disabled)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    static var isReminderLaunch: Bool { CommandLine.arguments.contains("--reminder") }

    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: AppSettings.defaults)
        if Self.isReminderLaunch { NSApp.setActivationPolicy(.accessory) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        if Self.isReminderLaunch {
            NSApp.windows.forEach { $0.orderOut(nil) }
            Task {
                await Reminder.runFromAgent()
                NSApp.terminate(nil)
            }
            return
        }
        if UserDefaults.standard.bool(forKey: AppSettings.setupDoneKey) {
            AgentService.syncRegistration()
        }
        AppModel.shared.checkForLintlessUpdate()
        #if DEBUG
        DebugSnapshots.runIfRequested()
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            AppModel.shared.section = .junk
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner]
    }
}

struct LintlessCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {}
        CommandGroup(after: .appInfo) {
            Button("Check for Lintless Updates…") { model.checkForLintlessUpdate(userInitiated: true) }
        }
        CommandGroup(after: .appSettings) {
            Button("Set Up Lintless…") { model.showingSetup = true }
        }
        CommandGroup(replacing: .help) {
            Link("Lintless on GitHub", destination: SelfUpdate.repository)
        }
        CommandMenu("Scan") {
            Button("Scan Again") { model.rescanCurrent() }
                .keyboardShortcut("r")
                .disabled(!model.canRescan)
            Button("Move Selection to Trash…") { model.requestRemovalForCurrent() }
                .keyboardShortcut(.delete)
                .disabled(!model.canRemove)
            Divider()
            Button("Scan Junk and Developer Files") { model.scanEverything() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        }
        CommandGroup(after: .sidebar) {
            ForEach(Array(SidebarItem.allCases.filter(model.isEnabled).prefix(9).enumerated()), id: \.element) { index, item in
                Button(item.title) { model.section = item }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
            Divider()
        }
    }
}
