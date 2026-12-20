import Foundation
import LintlessCore

enum PackageCopy {
    static var systemManagers: [String] { PackageManager.installed.filter(\.installsSystemWide).map(\.name) }

    static var managerList: String? {
        let names = PackageManager.installed.map(\.name)
        return names.isEmpty ? nil : ListFormatter.localizedString(byJoining: names)
    }

    static var updateSources: String {
        let sources = PackageManager.installed.map(\.name) + [String(localized: "App Store"), String(localized: "apps that update themselves")]
        return ListFormatter.localizedString(byJoining: sources)
    }

    static var developerSummary: String {
        let system = systemManagers
        return system.isEmpty
            ? String(localized: "node_modules, build folders, package caches and Xcode data.")
            : String(localized: "node_modules, build folders, package caches, Xcode data and old \(ListFormatter.localizedString(byJoining: system)) versions.")
    }

    static var developerPrompt: String {
        let system = systemManagers
        return system.isEmpty
            ? String(localized: "Finds node_modules and build folders of inactive projects, package manager caches and Xcode data.")
            : String(localized: "Finds node_modules and build folders of inactive projects, package manager caches, Xcode data and what \(ListFormatter.localizedString(byJoining: system)) no longer needs.")
    }

    static var uninstallerHint: String {
        let base = String(localized: "Select an app to see its support files, caches and preferences. Items matched only by name stay unselected.")
        return PackageManager.homebrew.isInstalled ? base + " " + String(localized: "Apps installed with Homebrew can also be removed with brew uninstall.") : base
    }

    static var updatesHint: String {
        let base = String(localized: "App Store apps open in the App Store, and apps that update themselves open so you can use their own update command.")
        guard let list = managerList else { return base }
        return String(localized: "Updates from \(list) run here, one package at a time.") + " " + base
    }

    static var updatesPrompt: String {
        String(localized: "Checks \(updateSources).")
    }
}
