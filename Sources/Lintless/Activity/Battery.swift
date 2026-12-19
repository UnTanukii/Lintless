import Foundation
import IOKit
import IOKit.ps
import LintlessCore
import ObjectiveC

nonisolated struct BatteryStatus: Sendable {
    enum Condition: Sendable { case normal, serviceRecommended, unknown(String) }

    var charge: Int
    var isCharging: Bool
    var isPluggedIn: Bool
    var cycleCount: Int
    var designCycles: Int
    var maximumCapacity: Int?
    var condition: Condition
    var temperature: Double?
    var optimizedCharging: Bool?
    var chargeLimit: Int?
}

nonisolated enum Battery {
    @concurrent static func read() async -> BatteryStatus? {
        guard var status = registry() else { return nil }
        async let profile = systemProfile()
        let charging = ChargingSettings.read()
        let (capacity, condition) = await profile
        status.maximumCapacity = capacity ?? status.maximumCapacity
        if let condition { status.condition = condition }
        status.optimizedCharging = charging.optimized
        status.chargeLimit = charging.limit
        return status
    }

    private static func registry() -> BatteryStatus? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = properties?.takeRetainedValue() as? [String: Any],
              (dict["BatteryInstalled"] as? Bool) ?? true else { return nil }
        let design = dict["DesignCapacity"] as? Int
        let rawMax = dict["AppleRawMaxCapacity"] as? Int
        let capacity = design.flatMap { design in rawMax.map { min(100, Int((Double($0) / Double(design) * 100).rounded())) } }
        return BatteryStatus(
            charge: (dict["CurrentCapacity"] as? Int) ?? 0,
            isCharging: (dict["IsCharging"] as? Bool) ?? false,
            isPluggedIn: (dict["ExternalConnected"] as? Bool) ?? false,
            cycleCount: (dict["CycleCount"] as? Int) ?? 0,
            designCycles: (dict["DesignCycleCount9C"] as? Int) ?? 1000,
            maximumCapacity: capacity,
            condition: .unknown(""),
            temperature: (dict["Temperature"] as? Int).map { Double($0) / 100 },
            optimizedCharging: nil,
            chargeLimit: nil
        )
    }

    private static func systemProfile() async -> (Int?, BatteryStatus.Condition?) {
        let result = await Shell.run("/usr/sbin/system_profiler", ["-json", "SPPowerDataType"])
        guard let json = try? JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any],
              let items = json["SPPowerDataType"] as? [[String: Any]],
              let health = items.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first else { return (nil, nil) }
        let capacity = (health["sppower_battery_health_maximum_capacity"] as? String)
            .flatMap { Int($0.filter(\.isNumber)) }
        let condition: BatteryStatus.Condition? = (health["sppower_battery_health"] as? String).map { value in
            switch value.lowercased() {
            case "good", "normal": .normal
            case let other where other.contains("service") || other.contains("poor") || other.contains("check"): .serviceRecommended
            default: .unknown(value)
            }
        }
        return (capacity, condition)
    }
}

nonisolated enum ChargingSettings {
    private typealias Initializer = @convention(c) (AnyObject, Selector, NSString) -> AnyObject?
    private typealias StateGetter = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt64
    private typealias LimitGetter = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> UInt8

    static func read() -> (optimized: Bool?, limit: Int?) {
        guard dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/Versions/A/PowerUI", RTLD_NOW) != nil,
              let type = NSClassFromString("PowerUISmartChargeClient") as? NSObject.Type,
              matches(type, "initWithClientName:", "@24@0:8@16"),
              let client = makeClient(type) else { return (nil, nil) }

        let optimized = state(client, type, "isSmartChargingCurrentlyEnabled:").map { $0 != 0 }
        var limit: Int?
        if state(client, type, "isMCLCurrentlyEnabled:") == 1,
           matches(type, "getMCLLimitWithError:", "C24@0:8^@16") {
            var error: NSError?
            let selector = NSSelectorFromString("getMCLLimitWithError:")
            let value = unsafeBitCast(class_getMethodImplementation(type, selector), to: LimitGetter.self)(client, selector, &error)
            if error == nil, value > 0, value < 100 { limit = Int(value) }
        } else if state(client, type, "isMCLCurrentlyEnabled:") == 0 {
            limit = 100
        }
        return (optimized, limit)
    }

    private static func makeClient(_ type: NSObject.Type) -> AnyObject? {
        let selector = NSSelectorFromString("initWithClientName:")
        let instance = type.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue()
        guard let instance else { return nil }
        return unsafeBitCast(class_getMethodImplementation(type, selector), to: Initializer.self)(instance, selector, "Lintless")
    }

    private static func state(_ client: AnyObject, _ type: AnyClass, _ name: String) -> UInt64? {
        guard matches(type, name, "Q24@0:8^@16") else { return nil }
        var error: NSError?
        let selector = NSSelectorFromString(name)
        let value = unsafeBitCast(class_getMethodImplementation(type, selector), to: StateGetter.self)(client, selector, &error)
        return error == nil ? value : nil
    }

    private static func matches(_ type: AnyClass, _ name: String, _ encoding: String) -> Bool {
        guard let method = class_getInstanceMethod(type, NSSelectorFromString(name)),
              let types = method_getTypeEncoding(method) else { return false }
        return String(cString: types) == encoding
    }
}
