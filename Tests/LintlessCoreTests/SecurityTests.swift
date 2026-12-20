import Foundation
import Testing
@testable import LintlessCore

@Suite struct SecurityTests {
    let unsigned: (String) -> SigningInfo = { _ in SigningInfo(kind: .unsigned) }
    let developer: (String) -> SigningInfo = { _ in SigningInfo(kind: .developer(team: "ABCDE12345")) }

    @Test func flagsMinersAndImpersonation() {
        let (_, miner) = SecurityScanner.analyze(path: "/bin/ls", name: "xmrig", cpuPercent: 0, isApp: false, home: "/Users/me", signing: unsigned)
        #expect(miner.contains(.minerName("xmrig")))
        let fake = Finding(kind: .process(pid: 1), name: "kernel_task", executable: "/Users/me/.x/kernel_task", signing: nil,
                           reasons: SecurityScanner.analyze(path: "/Users/me/.x/kernel_task", name: "kernel_task", cpuPercent: 0, isApp: false, home: "/Users/me", signing: unsigned).1)
        #expect(fake.reasons.contains(.impersonatesSystem("kernel_task")))
        #expect(fake.severity == .high)
    }

    @Test func toleratesDeveloperTools() {
        let (_, nvm) = SecurityScanner.analyze(path: "/bin/ls", name: "node", cpuPercent: 90, isApp: false, home: "/Users/me", signing: developer)
        #expect(nvm.isEmpty || nvm == [.heavyBackgroundCPU(90)])
        let (_, quiet) = SecurityScanner.analyze(path: "/bin/ls", name: "tool", cpuPercent: 5, isApp: false, home: "/Users/me", signing: unsigned)
        #expect(quiet.isEmpty)
    }

    @Test func flagsTemporaryLocations() {
        let (_, reasons) = SecurityScanner.analyze(path: "/private/tmp/does-not-exist-lintless", name: "helper", cpuPercent: 0, isApp: false, home: "/Users/me", signing: unsigned)
        #expect(reasons.contains(.runsFromTemporaryFolder))
        #expect(reasons.contains(.deletedWhileRunning))
    }

    @Test func safetyGuardProtectsImportantPaths() {
        let home = FileScanner.home
        #expect(SafetyGuard.check("/") != .allowed)
        #expect(SafetyGuard.check(home) != .allowed)
        #expect(SafetyGuard.check("\(home)/Documents") != .allowed)
        #expect(SafetyGuard.check("\(home)/Library/Keychains/login.keychain-db") != .allowed)
        #expect(SafetyGuard.check("\(home)/Library/Caches") != .allowed)
        #expect(SafetyGuard.check("/System/Library") != .allowed)
        #expect(SafetyGuard.check("/Applications/Utilities/Terminal.app") != .allowed)
        #expect(SafetyGuard.check("\(home)/Pictures/Photos Library.photoslibrary/x") != .allowed)
        #expect(SafetyGuard.check("relative/path") != .allowed)
        #expect(SafetyGuard.check("\(home)/Library/Caches/com.example.app") == .allowed)
        #expect(SafetyGuard.check("/Applications/Example.app") == .allowed)
    }

    @Test func leftoverMatchingNeedsWholeIdentifier() {
        #expect(AppInventory.matches("com.foo.bar.plist", bundleID: "com.foo.bar"))
        #expect(AppInventory.matches("ABCDE12345.com.foo.bar", bundleID: "com.foo.bar"))
        #expect(!AppInventory.matches("com.foo.barista.plist", bundleID: "com.foo.bar"))
    }
}

@Suite struct SecurityTrustTests {
    @Test func trustedSignatureClearsLocationWarnings() {
        let developer: (String) -> SigningInfo = { _ in SigningInfo(kind: .developer(team: "ABCDE12345")) }
        let path = FileScanner.home + "/Library/Caches"
        let (_, reasons) = SecurityScanner.analyze(path: "/private/tmp", name: "WidgetSmith", cpuPercent: 0, isApp: true, home: "/Users/me", signing: developer)
        #expect(reasons.isEmpty)
        #expect(!path.isEmpty)
    }
}

@Suite struct ScanCacheTests {
    @Test func dropsFilesThatNoLongerExist() throws {
        let kept = FileManager.default.temporaryDirectory.appendingPathComponent("lintless-kept-\(UUID().uuidString)")
        try Data("x".utf8).write(to: kept)
        defer { try? FileManager.default.removeItem(at: kept) }
        let name = "test-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(at: ScanCache.url(name)) }
        let group = CleanGroup(kind: .logs, items: [
            CleanItem(path: kept.path, size: 1),
            CleanItem(path: "/private/tmp/lintless-gone-\(UUID().uuidString)", size: 2),
        ])
        ScanCache(date: Date(), groups: [group]).save(name)
        let loaded = try #require(ScanCache.load(name))
        #expect(loaded.groups.flatMap(\.items).map(\.path) == [kept.path])
    }
}

@Suite struct BackgroundItemsTests {
    @Test func parsesOpenAtLoginApps() {
        let output = """
         #1:
                         UUID: A
                         Name: Swish
               Developer Name: Christian
                         Type: app (0x2)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 2.co.highlyopinionated.swish
                          URL: /Applications/Swish.app
            Bundle Identifier: co.highlyopinionated.swish
         #2:
                         Name: Code
                         Type: app (0x2)
                  Disposition: [disabled, allowed, not notified] (0x2)
                   Identifier: 2.com.microsoft.VSCode
         #3:
                         Name: helper
                         Type: legacy agent (0x10008)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 16.com.foo.helper
        """
        let items = BackgroundItems.parse(output)
        #expect(items.count == 3)
        #expect(items[2].kind == .agent)
        let apps = BackgroundItems.openAtLogin(items)
        #expect(apps.map(\.name) == ["Swish"])
        #expect(apps.first?.url == "/Applications/Swish.app")
    }
}

@Suite struct SelfUpdateTests {
    @Test func readsVersionFromInfoPlist() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>1.2.0</string></dict></plist>
        """
        let release = SelfUpdate.parse(Data(plist.utf8))
        #expect(release?.version == "1.2.0")
        #expect(Version.isNewer(release?.version ?? "", than: "1.0.0"))
        #expect(SelfUpdate.parse(Data("not a plist".utf8)) == nil)
    }
}

@Suite struct BackgroundAppsTests {
    @Test func groupsBackgroundTasksUnderTheirApp() {
        let output = """
         #1:
                         Name: Notion
                         Type: app (0x2)
                  Disposition: [disabled, allowed, not notified] (0x2)
                   Identifier: 2.notion.id
                          URL: /Applications/Notion.app
            Bundle Identifier: notion.id
         #2:
                         Name: Notion - background tasks
                         Type: background tasks (0x2000)
                  Disposition: [enabled, disallowed, notified] (0x9)
                   Identifier: 8192.notion.id
                     Last Use: 2026-12-11 16:16:03+01:00
            Parent Identifier: 2.notion.id
         #3:
                         Name: Swish
                         Type: app (0x2)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 2.co.swish
         #4:
                         Name: Swish - background tasks
                         Type: background tasks (0x2000)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 8192.co.swish
            Parent Identifier: 2.co.swish
        """
        let apps = BackgroundItems.backgroundApps(BackgroundItems.parse(output))
        #expect(apps.map(\.name) == ["Notion", "Swish"])
        #expect(apps[0].allowed == false)
        #expect(apps[0].lastUse != nil)
        #expect(apps[1].allowed)
    }

    @Test func averagesMemoryPerApp() {
        var history = UsageHistory()
        let sample = ProcessSample(id: "1", startedAt: .distantPast, key: "/A.app", name: "A", appPath: "/A.app", counters: .zero, memory: 100)
        history.record([sample], at: Date())
        var second = sample
        second.memory = 300
        history.record([second], at: Date())
        #expect(history.averageMemory(since: .distantPast)["/A.app"] == 200)
    }
}

@Suite struct CleanHistoryTests {
    @Test func addsUpEveryCleanup() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lintless-history-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var report = RemovalReport()
        report.freed = 1_000
        report.removed = ["/a", "/b"]
        CleanHistory.record(report, source: "junk", at: url)
        CleanHistory.record(report, source: "developer", at: url)
        CleanHistory.record(RemovalReport(), source: "junk", at: url)
        let summary = CleanHistory.summary(CleanHistory.load(from: url))
        #expect(summary.freed == 2_000)
        #expect(summary.items == 4)
        #expect(summary.cleanups == 2)
        #expect(summary.bySource["junk"] == 1_000)
    }
}

@Suite struct SpotlightAppsTests {
    @Test func keepsAppsBuiltInHomeOnly() {
        let home = "/Users/me"
        let paths = [
            "/Users/me/Development/TrimShot/build/TrimShot.app",
            "/Users/me/Library/Application Support/Foo/Helper.app",
            "/Users/me/Development/X/build/X.app/Contents/Helpers/Inner.app",
            "/Users/me/.Trash/Old.app",
            "/Users/me/Library/Developer/Xcode/DerivedData/A/Build/A.app",
            "/Users/me/Applications/Tool.app",
        ]
        #expect(AppInventory.filterSpotlightApps(paths, home: home) == ["/Users/me/Development/TrimShot/build/TrimShot.app"])
    }
}

@Suite struct SystemUpdatesTests {
    @Test func parsesSoftwareUpdateList() {
        let output = """
        Software Update Tool

        Finding available software
        Software Update found the following new or updated software:
        * Label: Command Line Tools for Xcode 27.3-27.3
        \tTitle: Command Line Tools for Xcode 27.3, Version: 27.3, Size: 525423KiB, Recommended: YES,\u{20}
        * Label: macOS 27.3-26C62
        \tTitle: macOS 27.3, Version: 27.3, Size: 7197086KiB, Recommended: YES, Action: restart,\u{20}
        """
        let updates = SystemUpdates.parse(output)
        #expect(updates.count == 2)
        #expect(updates[1].isMacOS)
        #expect(updates[1].needsRestart)
        #expect(updates[1].version == "27.3")
        #expect(updates[0].size == 525_423 * 1024)
        #expect(SystemUpdates.parse("Software Update Tool\n\nNo new software available.").isEmpty)
    }
}

@Suite struct PackageManagerTests {
    @Test func parsesMacPortsOutdated() {
        let updates = PackageUpdates.parsePortOutdated("gettext                        0.19.8.1_1 < 0.21_0\npython311   3.11.4_0 < 3.11.6_0 (epoch 0 > 0)\n")
        #expect(updates.map(\.name) == ["gettext", "python311"])
        #expect(updates[0].latest == "0.21_0")
    }

    @Test func parsesMacPortsInactive() {
        let ports = MacPorts.parseInactive("  gettext @0.19.8.1_1\n  python311 @3.11.4_0+lto+optimizations\n")
        #expect(ports.map(\.name) == ["gettext", "python311"])
        #expect(ports[1].version == "3.11.4_0")
    }

    @Test func parsesNixUpgrades() {
        let updates = PackageUpdates.parseNixUpgrades("upgrading 'hello-2.10' to 'hello-2.12.1'\nupgrading 'nix-index-0.1.7' to 'nix-index-0.1.8'\n")
        #expect(updates.map(\.name) == ["hello", "nix-index"])
        #expect(updates[0].installed == "2.10" && updates[0].latest == "2.12.1")
        #expect(Nix.parseGenerations("   1   2024-01-01 10:00:00   \n   2   2024-02-01 10:00:00   (current)\n") == 1)
    }

    @Test func parsesNodeOutdated() {
        let npm = Data(#"{"npm":{"current":"11.21.3","wanted":"12.2.3","latest":"12.2.3"},"typescript":{"current":"5.9.0","latest":"5.9.0"}}"#.utf8)
        #expect(PackageUpdates.parseNodeOutdated(npm, manager: .npm).map(\.name) == ["npm"])
        #expect(PackageUpdates.parseNodeOutdated(Data("".utf8), manager: .pnpm).isEmpty)
    }

    @Test func parsesPipxAndCargo() {
        let pipx = Data(#"{"venvs":{"black":{"metadata":{"main_package":{"package":"black","package_version":"24.1.0"}}}}}"#.utf8)
        #expect(PackageUpdates.parsePipxList(pipx).first?.1 == "24.1.0")
        let cargo = PackageUpdates.parseCargoList("ripgrep v14.1.0:\n    rg\ntool v0.1.0 (/Users/me/tool):\n    tool\n")
        #expect(cargo.map(\.0) == ["ripgrep"])
    }

    @Test func refusesArgumentsWithShellCharacters() async {
        let result = await Shell.runAsAdministrator("/usr/bin/true", ["name;echo", "hi"])
        #expect(!result.succeeded)
        #expect(result.error == "Refused an unexpected argument")
    }
}
