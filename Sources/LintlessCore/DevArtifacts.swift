import Foundation

public enum DevArtifacts {
    struct Rule {
        let name: String
        let marker: Marker

        enum Marker {
            case sibling([String])
            case inside(String)
            case always
        }
    }

    static let rules: [Rule] = [
        Rule(name: "node_modules", marker: .sibling(["package.json"])),
        Rule(name: ".next", marker: .sibling(["package.json"])),
        Rule(name: ".nuxt", marker: .sibling(["package.json"])),
        Rule(name: ".turbo", marker: .sibling(["package.json"])),
        Rule(name: ".parcel-cache", marker: .sibling(["package.json"])),
        Rule(name: ".svelte-kit", marker: .sibling(["package.json"])),
        Rule(name: ".angular", marker: .sibling(["package.json"])),
        Rule(name: ".build", marker: .sibling(["Package.swift"])),
        Rule(name: "Pods", marker: .sibling(["Podfile"])),
        Rule(name: "DerivedData", marker: .always),
        Rule(name: "target", marker: .sibling(["Cargo.toml", "pom.xml"])),
        Rule(name: ".venv", marker: .inside("pyvenv.cfg")),
        Rule(name: "venv", marker: .inside("pyvenv.cfg")),
        Rule(name: ".gradle", marker: .sibling(["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"])),
        Rule(name: "build", marker: .sibling(["build.gradle", "build.gradle.kts", "pubspec.yaml"])),
        Rule(name: ".dart_tool", marker: .sibling(["pubspec.yaml"])),
    ]

    static let ruleNames = Set(rules.map(\.name))
    static let skippedDirectories: Set<String> = [".git", ".hg", ".svn", "Library", ".Trash", "Applications"]

    public static var defaultRoots: [String] {
        let home = FileScanner.home
        return ["Development", "Developer", "Projects", "Code", "code", "dev", "src", "Sites", "repos", "GitHub"]
            .map { "\(home)/\($0)" }
            .filter(FileScanner.exists)
    }

    public static func isArtifact(name: String, in parent: String, siblings: Set<String>) -> Bool {
        guard let rule = rules.first(where: { $0.name == name }) else { return false }
        switch rule.marker {
        case .always: return true
        case .sibling(let markers): return markers.contains(where: siblings.contains)
        case .inside(let file): return FileScanner.exists("\(parent)/\(name)/\(file)")
        }
    }

    public static func scan(_ options: ScanOptions) async -> [CleanItem] {
        let roots = options.projectRoots.isEmpty ? defaultRoots : options.projectRoots
        let cutoff = Date().addingTimeInterval(-Double(options.projectInactivityDays) * 86_400)
        let found = await roots.concurrentMap { root in findArtifacts(root: root, options: options) }.flatMap { $0 }
        let sized = await found.concurrentMap(width: 8) { artifact in
            let size = FileScanner.allocatedSize(ofPath: artifact.path)
            let project = (artifact.path as NSString).deletingLastPathComponent
            let name = "\((project as NSString).lastPathComponent) › \(artifact.name)"
            return CleanItem(path: artifact.path, name: name, size: size, modified: artifact.lastActivity, recommended: artifact.lastActivity < cutoff,
                             note: restoreHint(for: artifact.name, project: project))
        }
        return sized.filter { $0.size > 0 }
    }

    static func restoreHint(for artifact: String, project: String) -> String {
        let has = { (file: String) in FileScanner.exists("\(project)/\(file)") }
        switch artifact {
        case "node_modules":
            let command = has("bun.lockb") || has("bun.lock") ? "bun install"
                : has("pnpm-lock.yaml") ? "pnpm install"
                : has("yarn.lock") ? "yarn install" : "npm install"
            return String(localized: "Dependencies. Run \(command) to get them back.")
        case "Pods": return String(localized: "CocoaPods dependencies. Run pod install to get them back.")
        case ".venv", "venv": return String(localized: "Python environment. Create it again and reinstall the requirements.")
        case ".build": return String(localized: "Swift build folder. The next swift build recreates it.")
        case "target": return String(localized: "Build folder. The next build recreates it.")
        case "DerivedData": return String(localized: "Xcode build data. The next build recreates it.")
        default: return String(localized: "Build cache. The next build or dev server recreates it.")
        }
    }

    struct Found: Sendable {
        let path: String
        let name: String
        let lastActivity: Date
    }

    static func findArtifacts(root: String, options: ScanOptions, maxDepth: Int = 6) -> [Found] {
        var found: [Found] = []
        var stack: [(String, Int)] = [(root, 0)]
        while let (dir, depth) = stack.popLast() {
            let entries = FileScanner.entries(atPath: dir)
            let names = Set(entries.map(\.name))
            var projectActivity: Date?
            for entry in entries where entry.kind == .directory {
                let path = "\(dir)/\(entry.name)"
                if options.isExcluded(path) { continue }
                if ruleNames.contains(entry.name), isArtifact(name: entry.name, in: dir, siblings: names) {
                    let activity = projectActivity ?? lastActivity(dir: dir, entries: entries)
                    projectActivity = activity
                    found.append(Found(path: path, name: entry.name, lastActivity: activity))
                    continue
                }
                if depth < maxDepth, !skippedDirectories.contains(entry.name), !FileScanner.isPackage(entry.name) {
                    stack.append((path, depth + 1))
                }
            }
        }
        return found
    }

    static func lastActivity(dir: String, entries: [DirEntry]) -> Date {
        let topLevel = entries.filter { !ruleNames.contains($0.name) && $0.name != ".DS_Store" }.map(\.modified)
        let git = ["\(dir)/.git/index", "\(dir)/.git/HEAD", "\(dir)/.git/FETCH_HEAD"].compactMap(FileScanner.modificationDate(ofPath:))
        return (topLevel + git).max() ?? .distantPast
    }
}
