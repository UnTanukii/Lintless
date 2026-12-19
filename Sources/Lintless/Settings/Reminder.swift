import Foundation
import LintlessCore
import UserNotifications

enum Reminder {
    static func requestPermissionIfNeeded() {
        guard UserDefaults.standard.bool(forKey: SharedSettings.reminderEnabled) else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func runFromAgent() async {
        let options = AppSettings.scanOptions
        async let junk = JunkScanner.systemJunk(options)
        async let developer = JunkScanner.developerJunk(options)
        let groups = await junk + developer
        let size = groups.flatMap(\.items).filter(\.recommended).reduce(0) { $0 + $1.size }
        guard size >= AppSettings.reminderThreshold else { return }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Lintless can free \(Format.bytes(size))")
        content.body = String(localized: "Caches, logs and build folders have grown since your last cleanup. Open Lintless to review them.")
        let request = UNNotificationRequest(identifier: "weekly-reminder", content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
        try? await Task.sleep(for: .seconds(1))
    }
}
