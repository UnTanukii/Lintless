import Foundation
import Testing
@testable import LintlessCore

@Suite struct FileScannerTests {
    @Test func listsEntriesWithKindsAndSizes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lintless-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data(count: 100_000).write(to: root.appendingPathComponent("big.bin"))
        try Data("hi".utf8).write(to: root.appendingPathComponent("sub/small.txt"))
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("link").path, withDestinationPath: "/tmp")
        defer { try? FileManager.default.removeItem(at: root) }

        let entries = FileScanner.entries(atPath: root.path)
        let byName = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0) })
        #expect(byName.count == 3)
        #expect(byName["sub"]?.kind == .directory)
        #expect(byName["link"]?.kind == .symlink)
        #expect(byName["big.bin"]?.kind == .file)
        #expect((byName["big.bin"]?.allocatedSize ?? 0) >= 100_000)
        #expect(abs((byName["big.bin"]?.modified.timeIntervalSinceNow ?? 999)) < 60)

        let total = FileScanner.allocatedSize(ofPath: root.path)
        #expect(total >= 100_002)
    }

    @Test func detectsPackages() {
        #expect(FileScanner.isPackage("Safari.app"))
        #expect(FileScanner.isPackage("Photos Library.photoslibrary"))
        #expect(!FileScanner.isPackage("notes.txt"))
    }
}
