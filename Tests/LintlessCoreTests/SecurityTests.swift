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
