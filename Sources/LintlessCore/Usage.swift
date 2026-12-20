import Darwin
import Foundation

public struct ProcessCounters: Codable, Sendable {
    public var energy: Double
    public var cpu: Double
    public var received: Double
    public var sent: Double

    public static let zero = ProcessCounters(energy: 0, cpu: 0, received: 0, sent: 0)

    public static func + (a: Self, b: Self) -> Self {
        Self(energy: a.energy + b.energy, cpu: a.cpu + b.cpu, received: a.received + b.received, sent: a.sent + b.sent)
    }

    func delta(from previous: Self) -> Self {
        Self(energy: max(0, energy - previous.energy), cpu: max(0, cpu - previous.cpu),
             received: max(0, received - previous.received), sent: max(0, sent - previous.sent))
    }

    var isZero: Bool { energy == 0 && cpu == 0 && received == 0 && sent == 0 }
}

public struct ProcessSample: Sendable {
    public let id: String
    public let startedAt: Date
    public let key: String
    public let name: String
    public let appPath: String?
    public var counters: ProcessCounters
    public var memory: Double = 0
}

public struct AppIdentity: Codable, Hashable, Sendable {
    public let name: String
    public let appPath: String?
}

public enum ProcessSampler {
    static let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    public static func sample(includeNetwork: Bool = true) -> [ProcessSample] {
        let network = includeNetwork ? networkBytes() : [:]
        let capacity = proc_listallpids(nil, 0) + 64
        guard capacity > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(capacity))
        let count = Int(proc_listallpids(&pids, capacity * Int32(MemoryLayout<pid_t>.size)))
        var samples: [ProcessSample] = []
        samples.reserveCapacity(count)
        var pathBuffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))

        for pid in pids.prefix(count) where pid > 0 {
            var bsd = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { continue }
            var usage = rusage_info_v6()
            let status = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            let net = network[pid]
            guard status == 0 || net != nil else { continue }

            let path = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0
                ? String(decoding: pathBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
                : ""
            let identity = identity(forExecutable: path, fallback: withUnsafeBytes(of: bsd.pbi_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) })
            let started = Date(timeIntervalSince1970: TimeInterval(bsd.pbi_start_tvsec) + TimeInterval(bsd.pbi_start_tvusec) / 1_000_000)
            let counters = ProcessCounters(
                energy: status == 0 ? Double(usage.ri_billed_energy) : 0,
                cpu: status == 0 ? Double(usage.ri_user_time + usage.ri_system_time) * timebase : 0,
                received: net?.received ?? 0,
                sent: net?.sent ?? 0
            )
            samples.append(ProcessSample(
                id: "\(pid)-\(bsd.pbi_start_tvsec)-\(bsd.pbi_start_tvusec)",
                startedAt: started, key: identity.appPath ?? identity.name, name: identity.name,
                appPath: identity.appPath, counters: counters,
                memory: status == 0 ? Double(usage.ri_phys_footprint) : 0
            ))
        }
        return samples
    }

    public static func identity(forExecutable path: String, fallback: String) -> AppIdentity {
        if let range = path.range(of: ".app/") {
            let appPath = String(path[..<range.lowerBound]) + ".app"
            return AppIdentity(name: ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension, appPath: appPath)
        }
        let name = path.isEmpty ? fallback : (path as NSString).lastPathComponent
        return AppIdentity(name: name.isEmpty ? fallback : name, appPath: nil)
    }

    public static func networkBytes() -> [pid_t: (received: Double, sent: Double)] {
        let result = Shell.runBlocking("/usr/bin/nettop", ["-P", "-L", "1", "-x", "-n", "-J", "bytes_in,bytes_out"])
        return parseNettop(result.output)
    }

    public static func parseNettop(_ output: String) -> [pid_t: (received: Double, sent: Double)] {
        var bytes: [pid_t: (received: Double, sent: Double)] = [:]
        for line in output.split(separator: "\n") {
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3, let dot = fields[0].lastIndex(of: "."),
                  let pid = pid_t(fields[0][fields[0].index(after: dot)...]),
                  let received = Double(fields[1]), let sent = Double(fields[2]) else { continue }
            bytes[pid] = (received, sent)
        }
        return bytes
    }
}

public struct MemoryStat: Codable, Sendable, Equatable {
    public var total: Double
    public var samples: Int
}

public struct UsageHistory: Codable, Sendable {
    public var memory: [String: [String: MemoryStat]]?
    public var lastSample: Date?
    public var snapshot: [String: ProcessCounters] = [:]
    public var hours: [String: [String: ProcessCounters]] = [:]
    public var apps: [String: AppIdentity] = [:]

    public init() {}

    public static var fileURL: URL {
        URL(fileURLWithPath: FileScanner.home).appendingPathComponent("Library/Application Support/Lintless/usage.json")
    }

    public static func load(from url: URL = fileURL) -> UsageHistory {
        guard let data = try? Data(contentsOf: url), let history = try? JSONDecoder().decode(UsageHistory.self, from: data) else { return UsageHistory() }
        return history
    }

    public func save(to url: URL = fileURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    public static func hourKey(_ date: Date) -> String { String(Int(date.timeIntervalSince1970 / 3600)) }

    public static func deltas(samples: [ProcessSample], previous: [String: ProcessCounters], previousDate: Date?) -> [String: ProcessCounters] {
        var totals: [String: ProcessCounters] = [:]
        for sample in samples {
            let delta: ProcessCounters
            if let before = previous[sample.id] {
                delta = sample.counters.delta(from: before)
            } else if let previousDate, sample.startedAt >= previousDate {
                delta = sample.counters
            } else {
                continue
            }
            if !delta.isZero { totals[sample.key, default: .zero] = totals[sample.key, default: .zero] + delta }
        }
        return totals
    }

    public mutating func record(_ samples: [ProcessSample], at date: Date = Date(), retentionDays: Int = 7) {
        let totals = Self.deltas(samples: samples, previous: snapshot, previousDate: lastSample)
        let hour = Self.hourKey(date)
        for (key, delta) in totals {
            hours[hour, default: [:]][key, default: .zero] = hours[hour, default: [:]][key, default: .zero] + delta
        }
        var footprints: [String: Double] = [:]
        for sample in samples where sample.memory > 0 { footprints[sample.key, default: 0] += sample.memory }
        var memoryHours = memory ?? [:]
        for (key, bytes) in footprints {
            var stat = memoryHours[hour, default: [:]][key] ?? MemoryStat(total: 0, samples: 0)
            stat.total += bytes
            stat.samples += 1
            memoryHours[hour, default: [:]][key] = stat
        }
        for sample in samples where totals[sample.key] != nil || footprints[sample.key] != nil {
            apps[sample.key] = AppIdentity(name: sample.name, appPath: sample.appPath)
        }
        snapshot = Dictionary(samples.map { ($0.id, $0.counters) }, uniquingKeysWith: { a, _ in a })
        lastSample = date
        let oldest = Int(date.timeIntervalSince1970 / 3600) - retentionDays * 24
        hours = hours.filter { (Int($0.key) ?? 0) > oldest }
        memory = memoryHours.filter { (Int($0.key) ?? 0) > oldest }
        let used = Set(hours.values.flatMap(\.keys)).union((memory ?? [:]).values.flatMap(\.keys))
        apps = apps.filter { used.contains($0.key) }
    }

    public func averageMemory(since start: Date) -> [String: Double] {
        let first = Int(start.timeIntervalSince1970 / 3600)
        var sums: [String: MemoryStat] = [:]
        for (hour, apps) in memory ?? [:] where (Int(hour) ?? 0) >= first {
            for (key, stat) in apps {
                var total = sums[key] ?? MemoryStat(total: 0, samples: 0)
                total.total += stat.total
                total.samples += stat.samples
                sums[key] = total
            }
        }
        return sums.compactMapValues { $0.samples > 0 ? $0.total / Double($0.samples) : nil }
    }

    public func totals(since start: Date) -> [String: ProcessCounters] {
        let first = Int(start.timeIntervalSince1970 / 3600)
        var result: [String: ProcessCounters] = [:]
        for (hour, apps) in hours where (Int(hour) ?? 0) >= first {
            for (key, value) in apps { result[key, default: .zero] = result[key, default: .zero] + value }
        }
        return result
    }

    public func hourly(since start: Date, key: String? = nil) -> [(hour: Date, counters: ProcessCounters)] {
        let first = Int(start.timeIntervalSince1970 / 3600)
        let last = Int(Date().timeIntervalSince1970 / 3600)
        guard first <= last else { return [] }
        return (first...last).map { hour in
            let apps = hours[String(hour)] ?? [:]
            let counters = key.map { apps[$0] ?? .zero } ?? apps.values.reduce(.zero, +)
            return (Date(timeIntervalSince1970: TimeInterval(hour) * 3600), counters)
        }
    }
}

public enum SharedSettings {
    public static var domain: CFString { "com.lintless.app" as CFString }
    public static let historyEnabled = "historyEnabled"
    public static let sampleMinutes = "sampleMinutes"
    public static let retentionDays = "retentionDays"
    public static let reminderEnabled = "reminderEnabled"
    public static let reminderIntervalDays = "reminderIntervalDays"
    public static let lastReminder = "lastReminder"

    public static func bool(_ key: String, default value: Bool) -> Bool {
        CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue(key as CFString, domain) as? Bool) ?? value
    }

    public static func int(_ key: String, default value: Int) -> Int {
        CFPreferencesAppSynchronize(domain)
        return (CFPreferencesCopyAppValue(key as CFString, domain) as? Int) ?? value
    }

    public static func date(_ key: String) -> Date? {
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue(key as CFString, domain) as? Date
    }

    public static func set(_ value: Any, for key: String) {
        CFPreferencesSetAppValue(key as CFString, value as CFPropertyList, domain)
        CFPreferencesAppSynchronize(domain)
    }
}
