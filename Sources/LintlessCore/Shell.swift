import Foundation

public struct ShellResult: Sendable {
    public let status: Int32
    public let output: String
    public let error: String

    public var succeeded: Bool { status == 0 }
}

public enum Shell {
    public static let searchPath: String = {
        let home = NSHomeDirectory()
        return ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/opt/local/bin", "/opt/local/sbin",
                "\(home)/.nix-profile/bin", "/nix/var/nix/profiles/default/bin",
                "\(home)/Library/pnpm", "\(home)/.cargo/bin", "\(home)/.local/bin",
                "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
    }()

    public static func runAsAdministrator(_ executable: String, _ arguments: [String]) async -> ShellResult {
        let safe = ([executable] + arguments).allSatisfy { $0.range(of: #"^[A-Za-z0-9@._+/=-]+$"#, options: .regularExpression) != nil }
        guard safe else { return ShellResult(status: -1, output: "", error: "Refused an unexpected argument") }
        let command = ([executable] + arguments).joined(separator: " ")
        return await run("/usr/bin/osascript", ["-e", "do shell script \"\(command)\" with administrator privileges"])
    }

    public static func find(_ tool: String) -> String? {
        for dir in searchPath.split(separator: ":") {
            let path = "\(dir)/\(tool)"
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    public static func run(_ executable: String, _ arguments: [String], environment: [String: String] = [:]) async -> ShellResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: runBlocking(executable, arguments, environment: environment))
            }
        }
    }

    public static func runBlocking(_ executable: String, _ arguments: [String], environment: [String: String] = [:]) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPath
        env["NO_COLOR"] = "1"
        env.merge(environment) { $1 }
        process.environment = env
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return ShellResult(status: -1, output: "", error: error.localizedDescription)
        }
        let errorData = LockedData()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            errorData.set(err.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        let outputData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        return ShellResult(
            status: process.terminationStatus,
            output: String(decoding: outputData, as: UTF8.self),
            error: String(decoding: errorData.get(), as: UTF8.self)
        )
    }
}

private final class LockedData: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func set(_ value: Data) { lock.withLock { data = value } }
    func get() -> Data { lock.withLock { data } }
}
