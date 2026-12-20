import Foundation
import LintlessCore

enum AppSettings {
    static let excludedPathsKey = "excludedPaths"
    static let projectRootsKey = "projectRoots"
    static let downloadsAgeKey = "downloadsAgeDays"
    static let inactivityKey = "projectInactivityDays"
    static let largeFileKey = "largeFileMinimumMB"
    static let duplicateKey = "duplicateMinimumMB"
    static let reminderThresholdKey = "reminderThresholdGB"
    static let refreshBrewKey = "refreshHomebrewBeforeCheck"
    static let checkSparkleKey = "checkSparkleFeeds"
    static let checkAppStoreKey = "checkAppStore"
    static let disabledSectionsKey = "disabledSections"
    static let setupDoneKey = "setupDone"
    static let checkSelfUpdateKey = "checkLintlessUpdates"
    static let lastSelfUpdateCheckKey = "lastLintlessUpdateCheck"

    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    static var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    static var defaults: [String: Any] {
        [
            SharedSettings.historyEnabled: true,
            SharedSettings.sampleMinutes: 5,
            SharedSettings.retentionDays: 7,
            SharedSettings.reminderEnabled: true,
            SharedSettings.reminderIntervalDays: 7,
            reminderThresholdKey: 2,
            downloadsAgeKey: 90,
            inactivityKey: 90,
            largeFileKey: 500,
            duplicateKey: 1,
            refreshBrewKey: true,
            checkSparkleKey: true,
            checkAppStoreKey: true,
            excludedPathsKey: [String](),
            projectRootsKey: [String](),
            disabledSectionsKey: [String](),
            setupDoneKey: false,
            checkSelfUpdateKey: true,
        ]
    }

    private static var store: UserDefaults { .standard }

    static var excludedPaths: [String] { store.stringArray(forKey: excludedPathsKey) ?? [] }
    static var projectRoots: [String] { store.stringArray(forKey: projectRootsKey) ?? [] }
    static var largeFileMinimum: Int64 { Int64(store.integer(forKey: largeFileKey)) * 1_000_000 }
    static var duplicateMinimum: Int64 { Int64(max(1, store.integer(forKey: duplicateKey))) * 1_000_000 }
    static var reminderThreshold: Int64 { Int64(store.integer(forKey: reminderThresholdKey)) * 1_000_000_000 }
    static var refreshHomebrew: Bool { store.bool(forKey: refreshBrewKey) }

    static func checkKey(_ manager: PackageManager) -> String { "checkUpdates.\(manager.rawValue)" }
    static func checks(_ manager: PackageManager) -> Bool { store.object(forKey: checkKey(manager)) as? Bool ?? true }
    static var checkSparkle: Bool { store.bool(forKey: checkSparkleKey) }
    static var checkAppStore: Bool { store.bool(forKey: checkAppStoreKey) }

    static var scanOptions: ScanOptions {
        ScanOptions(
            excludedPaths: excludedPaths,
            downloadsAgeDays: store.integer(forKey: downloadsAgeKey),
            projectRoots: projectRoots,
            projectInactivityDays: store.integer(forKey: inactivityKey)
        )
    }

    static func addExcludedPath(_ path: String) {
        var paths = excludedPaths
        guard !paths.contains(path) else { return }
        paths.append(path)
        store.set(paths, forKey: excludedPathsKey)
    }
}
