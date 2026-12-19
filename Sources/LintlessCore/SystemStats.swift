import Darwin
import Foundation

public struct MemoryStats: Sendable {
    public enum Pressure: Int, Sendable { case normal = 1, warning = 2, critical = 4 }

    public let total: Double
    public let appMemory: Double
    public let wired: Double
    public let compressed: Double
    public let cached: Double
    public let swapUsed: Double
    public let swapTotal: Double
    public let pressure: Pressure

    public var used: Double { appMemory + wired + compressed }
    public var usedRatio: Double { total > 0 ? min(1, used / total) : 0 }
}

public enum SystemStats {
    public static func memory() -> MemoryStats? {
        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        var stats = vm_statistics64_data_t()
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let page = Double(sysctlUInt64("hw.pagesize") ?? 16_384)
        let total = Double(sysctlUInt64("hw.memsize") ?? 0)
        let anonymous = Double(stats.internal_page_count) - Double(stats.purgeable_count)
        let app = max(0, anonymous) * page
        let wired = Double(stats.wire_count) * page
        let compressed = Double(stats.compressor_page_count) * page
        let cached = (Double(stats.external_page_count) + Double(stats.purgeable_count)) * page

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)

        var level: Int32 = 1
        var levelSize = MemoryLayout<Int32>.size
        sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &levelSize, nil, 0)

        return MemoryStats(
            total: total, appMemory: app, wired: wired, compressed: compressed, cached: cached,
            swapUsed: Double(swap.xsu_used), swapTotal: Double(swap.xsu_total),
            pressure: MemoryStats.Pressure(rawValue: Int(level)) ?? .normal
        )
    }

    public static func bootDate() -> Date? {
        var boottime = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boottime, &size, nil, 0) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(boottime.tv_sec) + TimeInterval(boottime.tv_usec) / 1_000_000)
    }

    static func sysctlUInt64(_ name: String) -> UInt64? {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }
}
