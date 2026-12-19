import Foundation

public enum SafetyGuard {
    public enum Verdict: Equatable, Sendable {
        case allowed
        case refused(String)
    }

    static let protectedHomeFolders: Set<String> = [
        "Desktop", "Documents", "Downloads", "Library", "Pictures", "Movies", "Music", "Applications", "Public",
        "Sites", ".ssh", ".gnupg", ".aws", ".kube", ".docker", ".config", ".local", ".Trash",
    ]

    static let protectedLibraryFolders: Set<String> = [
        "Keychains", "Mobile Documents", "CloudStorage", "Mail", "Messages", "Photos", "Calendars", "Contacts",
        "Accounts", "Safari", "Cookies", "Containers", "Group Containers", "Application Support", "Preferences",
        "Caches", "Logs", "LaunchAgents", "Developer", "Fonts", "Sharing", "IdentityServices", "Passes", "Finance",
        "Biome", "Autosave Information", "Shortcuts", "Reminders", "Notes",
    ]

    static let protectedSegments: [String] = [
        "/Library/Keychains/", "/Library/Mobile Documents/", "/Library/CloudStorage/", "/Library/Messages/",
        "/Library/Mail/V", "/.ssh/", "/.gnupg/", "/Library/Photos/", "/Library/Calendars/", "/Library/Accounts/",
    ]

    public static func check(_ rawPath: String, home: String = FileScanner.home) -> Verdict {
        guard rawPath.hasPrefix("/") else { return .refused("not an absolute path") }
        let path = URL(fileURLWithPath: rawPath).standardizedFileURL.resolvingSymlinksInPath().path
        let homePath = URL(fileURLWithPath: home).standardizedFileURL.resolvingSymlinksInPath().path

        if path == "/" || path == homePath { return .refused("root folder") }
        if path.contains("/../") { return .refused("relative segment") }

        let lower = path.lowercased()
        for ext in [".photoslibrary", ".musiclibrary", ".tvlibrary", ".imovielibrary", ".fcpbundle", ".logicx"] where lower.contains(ext) {
            return .refused("media library")
        }
        for segment in protectedSegments where (path + "/").contains(segment) {
            return .refused("personal data")
        }

        if path.hasPrefix(homePath + "/") {
            let relative = path.dropFirst(homePath.count + 1).split(separator: "/").map(String.init)
            if relative.count == 1, protectedHomeFolders.contains(relative[0]) { return .refused("home folder") }
            if relative.count == 2, relative[0] == "Library", protectedLibraryFolders.contains(relative[1]) { return .refused("Library folder") }
            if FileScanner.exists("\(path)/.git") { return .refused("project with its own history") }
            return .allowed
        }

        let components = path.split(separator: "/").map(String.init)
        if components.first == "Applications" {
            if components.count == 2, components[1].hasSuffix(".app") { return .allowed }
            if components.count == 3, components[1] != "Utilities", components[2].hasSuffix(".app") { return .allowed }
            return .refused("system applications folder")
        }
        return .refused("outside your home folder")
    }

    public static func isAllowed(_ path: String) -> Bool { check(path) == .allowed }
}
