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

    private static var buildIdentity: String {
        let agent = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/Lintless History").path
        let modified = (try? FileManager.default.attributesOfItem(atPath: agent)[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(Bundle.main.bundlePath)@\(Int(modified))"
    }

    private static var historyIsStale: Bool {
        guard UserDefaults.standard.bool(forKey: SharedSettings.historyEnabled),
              let modified = try? FileManager.default.attributesOfItem(atPath: UsageHistory.fileURL.path)[.modificationDate] as? Date
        else { return false }
        return Date().timeIntervalSince(modified) > 20 * 60
    }

    static func syncRegistration() {
        let store = UserDefaults.standard
        let appPath = buildIdentity
        Task {
            do {
                if isNeeded {
                    let moved = store.string(forKey: registeredPathKey) != appPath || historyIsStale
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
