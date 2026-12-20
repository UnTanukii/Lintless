import AppKit
import LintlessCore
import SwiftUI

nonisolated enum Format {
    static func bytes(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: value)
    }

    static func bytes(_ value: Double) -> String { bytes(Int64(value)) }

    static func path(_ path: String) -> String {
        let home = FileScanner.home
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    static func relative(_ date: Date?) -> String {
        guard let date, date > .distantPast else { return "" }
        return date.formatted(.relative(presentation: .named))
    }

    static func energy(nanojoules: Double) -> String {
        let wattHours = nanojoules / 3.6e12
        if wattHours < 1 { return "\((wattHours * 1000).formatted(.number.precision(.fractionLength(0...1)))) mWh" }
        return "\(wattHours.formatted(.number.precision(.fractionLength(0...1)))) Wh"
    }

    static func power(watts: Double) -> String {
        if watts < 1 { return "\((watts * 1000).formatted(.number.precision(.fractionLength(0)))) mW" }
        return "\(watts.formatted(.number.precision(.fractionLength(0...1)))) W"
    }

    static func impactScore(energy: Double, cpu: Double, seconds: Double) -> Double {
        guard seconds > 0 else { return 0 }
        return max(energy / seconds / 1e4, cpu / seconds / 1e7)
    }

    static func impact(_ score: Double) -> String {
        score.formatted(.number.precision(.fractionLength(score < 10 ? 1 : 0)))
    }

    static func duration(nanoseconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = nanoseconds >= 3.6e12 ? [.hour, .minute] : [.minute, .second]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: nanoseconds / 1e9) ?? ""
    }

    static func rate(bytesPerSecond: Double) -> String {
        String(localized: "\(bytes(bytesPerSecond))/s")
    }
}

extension CleanKind {
    var title: String {
        switch self {
        case .userCaches: String(localized: "App caches")
        case .logs: String(localized: "Logs")
        case .crashReports: String(localized: "Crash reports")
        case .mailDownloads: String(localized: "Mail attachments")
        case .oldDownloads: String(localized: "Old downloads")
        case .savedStates: String(localized: "Saved window states")
        case .inactiveProjects: String(localized: "Project dependencies and builds")
        case .packageCaches: String(localized: "Package manager caches")
        case .xcodeDerivedData: String(localized: "Xcode DerivedData")
        case .xcodeDeviceSupport: String(localized: "Device support files")
        case .xcodeArchives: String(localized: "Xcode archives")
        case .simulators: String(localized: "Unavailable simulators")
        case .homebrewCleanup: String(localized: "Old Homebrew versions and downloads")
        case .homebrewOrphans: String(localized: "Unused Homebrew dependencies")
        case .macportsCleanup: String(localized: "Old MacPorts versions and downloads")
        case .nixGarbage: String(localized: "Unused Nix packages")
        case .largeFiles: String(localized: "Large files")
        case .duplicates: String(localized: "Duplicates")
        case .appLeftovers: String(localized: "Leftovers")
        }
    }

    var detail: String {
        switch self {
        case .userCaches: String(localized: "Apps rebuild these files when they need them. Quit apps first for the best result.")
        case .logs: String(localized: "Diagnostic text files written by apps.")
        case .crashReports: String(localized: "Reports kept after an app quit unexpectedly.")
        case .mailDownloads: String(localized: "Copies of attachments you opened in Mail. The originals stay in your mail.")
        case .oldDownloads: String(localized: "Files in Downloads you have not touched for a while. Nothing is selected for you.")
        case .savedStates: String(localized: "Window positions apps restore at launch.")
        case .inactiveProjects: String(localized: "node_modules, .build, Pods, target and similar folders. A reinstall or a build brings them back. Projects you used recently stay unselected.")
        case .packageCaches: String(localized: "Downloaded packages kept by npm, pnpm, Yarn, pip, Cargo, Gradle and others.")
        case .xcodeDerivedData: String(localized: "Build products and indexes. Xcode rebuilds them on the next build.")
        case .xcodeDeviceSupport: String(localized: "Symbols copied from your devices. The newest version of each platform stays unselected.")
        case .xcodeArchives: String(localized: "App archives you may need to symbolicate crash reports. Nothing is selected for you.")
        case .simulators: String(localized: "Simulators for runtimes that are no longer installed. Removed with simctl, not moved to the Trash.")
        case .homebrewCleanup: String(localized: "Runs brew cleanup. This can't be undone, but Homebrew downloads them again if needed.")
        case .homebrewOrphans: String(localized: "Formulae installed as dependencies that nothing needs anymore. Runs brew uninstall.")
        case .macportsCleanup: String(localized: "Inactive port versions and source downloads. Runs port reclaim, and macOS asks for your password because MacPorts installs for all users.")
        case .nixGarbage: String(localized: "Store paths nothing uses and old profile versions. Runs nix-collect-garbage -d. This can't be undone.")
        case .largeFiles: String(localized: "Files in your home folder above the size set in Settings. Nothing is selected for you.")
        case .duplicates: String(localized: "Identical files. The oldest copy of each set stays unselected.")
        case .appLeftovers: String(localized: "Files in Library whose app is no longer installed. Check each one before removing it.")
        }
    }
}

nonisolated enum UsageLevel: Sendable {
    case low, moderate, high

    static func share(_ fraction: Double) -> UsageLevel {
        fraction >= 0.15 ? .high : fraction >= 0.03 ? .moderate : .low
    }

    static func memory(_ bytes: Double, total: Double) -> UsageLevel {
        guard total > 0 else { return .low }
        let fraction = bytes / total
        return fraction >= 0.08 ? .high : fraction >= 0.02 ? .moderate : .low
    }

    var title: String {
        switch self {
        case .low: String(localized: "Low")
        case .moderate: String(localized: "Moderate")
        case .high: String(localized: "High")
        }
    }
}
