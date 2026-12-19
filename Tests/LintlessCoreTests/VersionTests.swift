import CoreGraphics
import Foundation
import Testing
@testable import LintlessCore

@Suite struct VersionTests {
    @Test(arguments: [
        ("1.2.10", "1.2.9"), ("2.0", "1.99.99"), ("1.0.1", "1.0"), ("1.0", "1.0b2"), ("1.0b2", "1.0b1"), ("159.0.8154.113", "159.0.8154.59"),
    ])
    func newer(_ pair: (String, String)) {
        #expect(Version.isNewer(pair.0, than: pair.1))
        #expect(!Version.isNewer(pair.1, than: pair.0))
    }

    @Test func equalVersions() {
        #expect(Version.compare("1.0", "1.0.0") == .orderedSame)
        #expect(Version.compare("3.1", "3.1") == .orderedSame)
    }

    @Test func parsesAppcastAndSkipsBetaChannel() {
        let xml = """
        <?xml version="1.0"?>
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
        <item><title>2</title><sparkle:version>200</sparkle:version><sparkle:shortVersionString>2.0</sparkle:shortVersionString></item>
        <item><title>3 beta</title><sparkle:channel>beta</sparkle:channel><sparkle:version>300</sparkle:version></item>
        <item><title>1</title><enclosure url="x" sparkle:version="100" sparkle:shortVersionString="1.0"/></item>
        </channel></rss>
        """
        #expect(Sparkle.parse(Data(xml.utf8)) == AppcastRelease(version: "200", shortVersion: "2.0"))
    }
}

@Suite struct ParserTests {
    @Test func parsesBrewCleanupPreview() {
        let output = """
        Would remove: /Users/me/Library/Caches/Homebrew/abseil--20260817.0 (1.9MB)
        Would remove: /opt/homebrew/Cellar/node/24.1.0 (2,431 files, 98.2MB)
        ==> This operation would free approximately 100.1MB of disk space.
        """
        let lines = Homebrew.parseCleanupLines(output)
        #expect(lines.count == 2)
        #expect(lines[0].path == "/Users/me/Library/Caches/Homebrew/abseil--20260817.0")
        #expect(lines[0].size == 1_900_000)
        #expect(lines[1].size == 98_200_000)
        #expect(JunkScanner.brewEntryName(lines[1].path) == "node 24.1.0")
        #expect(Homebrew.parseCleanupSize(output) == 100_100_000)
    }

    @Test func parsesBrewOutdatedAndAutoremove() {
        let json = #"{"formulae":[{"name":"node","installed_versions":["24.1.0"],"current_version":"24.2.0","pinned":false}],"casks":[{"name":"google-chrome","installed_versions":["1"],"current_version":"2"}]}"#
        let packages = Homebrew.parseOutdated(Data(json.utf8))
        #expect(packages.map(\.name) == ["google-chrome", "node"])
        #expect(packages.first?.isCask == true)
        #expect(Homebrew.parseAutoremove("==> Would autoremove 2 unneeded formulae:\nlibfoo\nlibbar\n") == ["libfoo", "libbar"])
    }

    @Test func parsesMasNettopAndLaunchctl() {
        let mas = MacAppStore.parseOutdated("497799835 Xcode (15.0 -> 15.1)\n")
        #expect(mas.first?.name == "Xcode" && mas.first?.latest == "15.1")
        let net = ProcessSampler.parseNettop(",bytes_in,bytes_out,\nGoogle Chrome H.1234,500,20,\n")
        #expect(net[1234]?.received == 500 && net[1234]?.sent == 20)
        let disabled = LaunchItems.parseDisabled("\tdisabled services = {\n\t\t\"com.foo\" => disabled\n\t\t\"com.bar\" => enabled\n\t}")
        #expect(disabled == ["com.foo"])
    }

    @Test func recognizesBundleIdentifiersInFileNames() {
        #expect(AppInventory.bundleIdentifier(fromFileName: "com.google.Chrome.plist") == "com.google.Chrome")
        #expect(AppInventory.bundleIdentifier(fromFileName: "com.foo.bar.savedState") == "com.foo.bar")
        #expect(AppInventory.bundleIdentifier(fromFileName: "Google") == nil)
        #expect(AppInventory.bundleIdentifier(fromFileName: "Version 1.2.3") == nil)
    }

    @Test func usageDeltasIgnoreProcessesSeenForTheFirstTime() {
        let past = Date(timeIntervalSince1970: 1_000)
        let old = ProcessSample(id: "1-1", startedAt: Date(timeIntervalSince1970: 0), key: "A", name: "A", appPath: nil,
                                counters: ProcessCounters(energy: 100, cpu: 10, received: 5, sent: 5))
        let fresh = ProcessSample(id: "2-2", startedAt: Date(timeIntervalSince1970: 2_000), key: "B", name: "B", appPath: nil,
                                  counters: ProcessCounters(energy: 40, cpu: 4, received: 1, sent: 1))
        let unknown = ProcessSample(id: "3-3", startedAt: Date(timeIntervalSince1970: 0), key: "C", name: "C", appPath: nil,
                                    counters: ProcessCounters(energy: 999, cpu: 9, received: 9, sent: 9))
        let previous = ["1-1": ProcessCounters(energy: 60, cpu: 4, received: 5, sent: 2)]
        let deltas = UsageHistory.deltas(samples: [old, fresh, unknown], previous: previous, previousDate: past)
        #expect(deltas["A"]?.energy == 40)
        #expect(deltas["A"]?.sent == 3)
        #expect(deltas["B"]?.energy == 40)
        #expect(deltas["C"] == nil)
    }

    @Test func treemapFillsTheBounds() {
        let rects = Treemap.layout(sizes: [6, 6, 4, 3, 2, 2, 1], in: CGRect(x: 0, y: 0, width: 600, height: 400))
        let area = rects.reduce(0) { $0 + $1.rect.width * $1.rect.height }
        #expect(rects.count == 7)
        #expect(abs(area - 240_000) < 1)
        #expect(rects.allSatisfy { $0.rect.maxX <= 600.001 && $0.rect.maxY <= 400.001 })
    }

    @Test func detectsProjectArtifacts() {
        #expect(DevArtifacts.isArtifact(name: "node_modules", in: "/p", siblings: ["package.json"]))
        #expect(!DevArtifacts.isArtifact(name: "node_modules", in: "/p", siblings: []))
        #expect(DevArtifacts.isArtifact(name: "target", in: "/p", siblings: ["Cargo.toml"]))
        #expect(!DevArtifacts.isArtifact(name: "build", in: "/p", siblings: ["package.json"]))
    }
}
