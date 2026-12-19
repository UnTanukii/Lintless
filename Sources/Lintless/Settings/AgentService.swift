import Foundation
import LintlessCore
import ServiceManagement

enum AgentService {
    static let plistName = "com.lintless.agent.plist"
    static var service: SMAppService { .agent(plistName: plistName) }

    static var isNeeded: Bool {
        let store = UserDefaults.standard
        return store.bool(forKey: SharedSettings.historyEnabled) || store.bool(forKey: SharedSettings.reminderEnabled)
    }

    static var status: SMAppService.Status { service.status }

    static func syncRegistration() {
        do {
            if isNeeded {
                if service.status != .enabled { try service.register() }
            } else if service.status != .notRegistered {
                try service.unregister()
            }
        } catch {
            NSLog("Lintless: agent registration failed: \(error.localizedDescription)")
        }
    }

    static func clearHistory() {
        try? FileManager.default.removeItem(at: UsageHistory.fileURL)
    }
}
