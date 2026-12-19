import Darwin
import Foundation
import Security

public struct SigningInfo: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case apple, developer(team: String), adHoc, unsigned, invalid }
    public let kind: Kind

    public var isTrusted: Bool {
        switch kind {
        case .apple, .developer: true
        default: false
        }
    }
}

public struct Finding: Identifiable, Sendable {
    public enum Severity: Int, Sendable, Comparable {
        case low = 0, medium = 1, high = 2
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    public enum Reason: Hashable, Sendable {
        case minerName(String)
        case impersonatesSystem(String)
        case runsFromTemporaryFolder
        case runsFromHiddenFolder
        case deletedWhileRunning
        case unsignedHeavyCPU(Int)
        case unsigned
        case heavyBackgroundCPU(Int)
        case launchesScript
        case fakeAppleLabel
        case keepsRestarting
    }

    public var id: String { kind.id }
    public let kind: Kind
    public let name: String
    public let executable: String
    public let signing: SigningInfo?
    public let reasons: [Reason]

    public enum Kind: Sendable {
        case process(pid: Int32)
        case launchItem(plist: String)

        var id: String {
            switch self {
            case .process(let pid): "pid:\(pid)"
            case .launchItem(let plist): "plist:\(plist)"
            }
        }
    }

    public var severity: Severity {
        let high: Set<Reason> = reasons.filter {
            switch $0 {
            case .minerName, .impersonatesSystem, .fakeAppleLabel: true
            default: false
            }
        }.reduce(into: Set()) { $0.insert($1) }
        if !high.isEmpty { return .high }
        let weak = reasons.allSatisfy {
            switch $0 {
            case .unsigned, .heavyBackgroundCPU, .keepsRestarting: true
            default: false
            }
        }
        return weak ? .low : (reasons.count >= 3 ? .high : .medium)
    }
}

public enum SecurityScanner {
    static let minerNames = [
        "xmrig", "minerd", "cpuminer", "ethminer", "nbminer", "t-rex", "lolminer", "phoenixminer", "xmr-stak", "nanominer",
        "teamredminer", "gminer", "bfgminer", "cgminer", "srbminer", "ccminer", "kdevtmpfsi", "kinsing",
    ]

    static let systemNames: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow", "mds", "mds_stores", "mdworker", "mdworker_shared", "trustd",
        "syspolicyd", "softwareupdated", "cloudd", "bird", "apsd", "coreaudiod", "bluetoothd", "airportd", "configd", "powerd",
        "securityd", "opendirectoryd", "notifyd", "distnoted", "cfprefsd", "UserEventAgent", "Finder", "Dock", "SystemUIServer",
        "sharingd", "rapportd", "nsurlsessiond", "XProtect", "MRT", "com.apple.WebKit.WebContent",
    ]

    static let systemPrefixes = ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/", "/private/var/db/", "/Applications/Safari.app/"]
    static let temporaryPrefixes = ["/tmp/", "/private/tmp/", "/var/tmp/", "/private/var/tmp/", "/private/var/folders/", "/var/folders/", "/Users/Shared/"]
    static let knownHiddenFolders: Set<String> = [
        ".nvm", ".cargo", ".rustup", ".bun", ".deno", ".volta", ".pyenv", ".rbenv", ".local", ".vscode", ".vscode-server", ".cursor",
        ".npm", ".gradle", ".m2", ".sdkman", ".asdf", ".orbstack", ".docker", ".colima", ".codeium", ".windsurf", ".claude", ".config",
        ".fnm", ".jenv", ".goenv", ".nodenv", ".mint", ".swiftpm", ".oh-my-zsh", ".bin", ".dotnet", ".android", ".gem", ".cache",
    ]

    private static let cache = SigningCache()

    public static func signing(of path: String) -> SigningInfo {
        if let cached = cache.get(path) { return cached }
        let info = computeSigning(path)
        cache.set(path, info)
        return info
    }

    static func computeSigning(_ path: String) -> SigningInfo {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code else {
            return SigningInfo(kind: .unsigned)
        }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return SigningInfo(kind: .unsigned) }
        if dict[kSecCodeInfoIdentifier as String] == nil { return SigningInfo(kind: .unsigned) }
        let flags = (dict[kSecCodeInfoFlags as String] as? UInt32) ?? 0
        if flags & 0x2 != 0 { return SigningInfo(kind: .adHoc) }
        guard SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: 1 << 2), nil) == errSecSuccess else { return SigningInfo(kind: .invalid) }
        var requirement: SecRequirement?
        if SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess, let requirement,
           SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: 1 << 2), requirement) == errSecSuccess {
            return SigningInfo(kind: .apple)
        }
        return SigningInfo(kind: .developer(team: (dict[kSecCodeInfoTeamIdentifier as String] as? String) ?? ""))
    }

    public static func analyze(path: String, name: String, cpuPercent: Int, isApp: Bool, home: String = FileScanner.home,
                               signing: (String) -> SigningInfo = SecurityScanner.signing(of:)) -> (SigningInfo?, [Finding.Reason]) {
        var reasons: [Finding.Reason] = []
        let lowerName = name.lowercased()
        let lowerPath = path.lowercased()
        if let miner = minerNames.first(where: { lowerName.contains($0) || (lowerPath as NSString).lastPathComponent.contains($0) }) {
            reasons.append(.minerName(miner))
        }
        let isSystemLocation = systemPrefixes.contains { path.hasPrefix($0) }
        if path.isEmpty {
            return (nil, reasons)
        }
        if systemNames.contains(name), !isSystemLocation {
            reasons.append(.impersonatesSystem(name))
        }
        if temporaryPrefixes.contains(where: { path.hasPrefix($0) }) {
            reasons.append(.runsFromTemporaryFolder)
        }
        if path.hasPrefix(home + "/") {
            let parts = path.dropFirst(home.count + 1).split(separator: "/").dropLast()
            if parts.contains(where: { $0.hasPrefix(".") && !knownHiddenFolders.contains(String($0)) }) {
                reasons.append(.runsFromHiddenFolder)
            }
        }
        if !FileScanner.exists(path) {
            reasons.append(.deletedWhileRunning)
            return (nil, reasons)
        }
        if isSystemLocation && reasons.isEmpty { return (SigningInfo(kind: .apple), []) }
        let info = signing(path)
        if info.kind == .apple { return (info, reasons.filter { if case .minerName = $0 { true } else { false } }) }
        if info.isTrusted {
            reasons.removeAll { $0 == .runsFromTemporaryFolder || $0 == .runsFromHiddenFolder }
        }
        if !info.isTrusted {
            if cpuPercent >= 50 { reasons.append(.unsignedHeavyCPU(cpuPercent)) }
            else if !reasons.isEmpty { reasons.append(.unsigned) }
        } else if cpuPercent >= 80, !isApp {
            reasons.append(.heavyBackgroundCPU(cpuPercent))
        }
        return (info, reasons)
    }

    public static func scanProcesses() async -> [Finding] {
        let first = ProcessSampler.sample(includeNetwork: false)
        try? await Task.sleep(for: .seconds(2))
        let second = ProcessSampler.sample(includeNetwork: false)
        let before = Dictionary(first.map { ($0.id, $0.counters.cpu) }, uniquingKeysWith: { a, _ in a })
        var findings: [Finding] = []
        var pathBuffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let myPID = getpid()
        for sample in second {
            guard let pid = Int32(sample.id.split(separator: "-").first ?? ""), pid != myPID else { continue }
            let cpu = before[sample.id].map { Int(((sample.counters.cpu - $0) / 2e9 * 100).rounded()) } ?? 0
            let path = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0
                ? String(decoding: pathBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : ""
            let processName = path.isEmpty ? sample.name : (path as NSString).lastPathComponent
            let (signing, reasons) = analyze(path: path, name: processName, cpuPercent: cpu, isApp: sample.appPath != nil)
            guard !reasons.isEmpty else { continue }
            findings.append(Finding(kind: .process(pid: pid), name: sample.name, executable: path, signing: signing, reasons: reasons))
        }
        return findings
    }

    public static func scanLaunchItems(_ items: [LaunchItem]) async -> [Finding] {
        items.compactMap { item in
            var reasons: [Finding.Reason] = []
            let program = item.program
            if item.label.hasPrefix("com.apple."), !program.isEmpty, !systemPrefixes.contains(where: { program.hasPrefix($0) }) {
                reasons.append(.fakeAppleLabel)
            }
            if let plist = NSDictionary(contentsOfFile: item.path) as? [String: Any],
               let arguments = plist["ProgramArguments"] as? [String] {
                let joined = arguments.joined(separator: " ").lowercased()
                let shells = ["/bin/sh", "/bin/bash", "/bin/zsh", "osascript", "python", "perl", "ruby"]
                if shells.contains(where: { joined.hasPrefix($0) || joined.contains("/\($0)") }),
                   ["curl ", "wget ", "base64", " -c ", "| sh", "|sh", "eval"].contains(where: joined.contains) {
                    reasons.append(.launchesScript)
                }
            }
            if !program.isEmpty, program.hasPrefix("/"), FileScanner.exists(program) {
                let (_, programReasons) = analyze(path: program, name: (program as NSString).lastPathComponent, cpuPercent: 0, isApp: false)
                reasons += programReasons.filter {
                    switch $0 {
                    case .runsFromTemporaryFolder, .runsFromHiddenFolder, .minerName, .impersonatesSystem: true
                    default: false
                    }
                }
                if !reasons.isEmpty, FileScanner.exists(program), !signing(of: program).isTrusted { reasons.append(.unsigned) }
            }
            guard !reasons.isEmpty else { return nil }
            return Finding(kind: .launchItem(plist: item.path), name: item.label, executable: program,
                           signing: program.hasPrefix("/") && FileScanner.exists(program) ? signing(of: program) : nil, reasons: reasons)
        }
    }

    public static func terminate(pid: Int32, force: Bool) -> Bool {
        kill(pid, force ? SIGKILL : SIGTERM) == 0
    }
}

private final class SigningCache: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: SigningInfo] = [:]

    func get(_ key: String) -> SigningInfo? { lock.withLock { values[key] } }
    func set(_ key: String, _ value: SigningInfo) { lock.withLock { values[key] = value } }
}
