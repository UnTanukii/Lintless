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

    private static let registeredPathKey = "agentRegisteredAppPath"

    static func syncRegistration() {
        let store = UserDefaults.standard
        let appPath = Bundle.main.bundlePath
        Task {
            do {
                if isNeeded {
                    let moved = store.string(forKey: registeredPathKey) != appPath
                    if moved, service.status != .notRegistered { try? await service.unregister() }
                    if moved || service.status != .enabled {
                        try service.register()
                        store.set(appPath, forKey: registeredPathKey)
                    }
                } else if service.status != .notRegistered {
                    try await service.unregister()
                    store.removeObject(forKey: registeredPathKey)
                }
            } catch {
                NSLog("Lintless: agent registration failed: \(error.localizedDescription)")
            }
        }
    }

    static func clearHistory() {
        try? FileManager.default.removeItem(at: UsageHistory.fileURL)
    }
}
