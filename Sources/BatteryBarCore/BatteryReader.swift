import Foundation
import IOKit
import IOKit.ps

struct HardwareReading: Equatable {
    var percent: Int = 0
    var currentMah: Int?
    var currentMaxMah: Int?
    var originalMaxMah: Int?
    var isCharging: Bool = false
    var isPluggedIn: Bool = false
    var isFullyCharged: Bool = false
    var timeToEmpty: TimeInterval?
    var timeToFull: TimeInterval?
    var cycleCount: Int?
    var temperatureC: Double?
    var milliamps: Int?
    var millivolts: Int?
    var serial: String?

    var watts: Double? {
        guard let milliamps, let millivolts else { return nil }
        return BatteryMath.watts(milliamps: milliamps, millivolts: millivolts)
    }
}

struct BatteryProfile: Equatable {
    var healthStatus: String = "…"
    var manufactureDate: String = "…"
    var age: String = "…"

    static let placeholder = BatteryProfile()
    static let unknown = BatteryProfile(healthStatus: "Unknown", manufactureDate: "Unknown", age: "Unknown")

    static func load(now: Date = Date()) -> BatteryProfile {
        let text = Shell.run("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"])
        return parse(json: text, now: now)
    }

    static func parse(json: String, now: Date) -> BatteryProfile {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPPowerDataType"] as? [[String: Any]]
        else { return .unknown }

        var condition: String?
        var manufactured: String?
        for item in items {
            if let health = item["sppower_battery_health_info"] as? [String: Any] {
                condition = health["sppower_battery_health"] as? String ?? condition
            }
            if let model = item["sppower_battery_model_info"] as? [String: Any] {
                manufactured = model["sppower_battery_health_manufacture_date"] as? String ?? manufactured
            }
        }

        var profile = BatteryProfile.unknown
        profile.healthStatus = BatteryMath.healthStatus(from: condition)
        if let manufactured, BatteryMath.parseMonthYear(manufactured) != nil {
            profile.manufactureDate = manufactured
            if let date = BatteryMath.parseMonthYear(manufactured) {
                profile.age = BatteryMath.age(from: date, now: now)
            }
        }
        return profile
    }
}

enum BatteryReader {
    static func readHardware() -> HardwareReading {
        var reading = HardwareReading()
        applyPowerSource(to: &reading)
        applyRegistry(to: &reading)
        if reading.percent == 0, let mah = reading.currentMah, let max = reading.currentMaxMah, max > 0 {
            reading.percent = Int((Double(mah) / Double(max) * 100).rounded())
        }
        return reading
    }

    private static func applyPowerSource(to reading: inout HardwareReading) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return }
        guard let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }

        for item in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, item)?.takeUnretainedValue() as? [String: Any] else { continue }
            let type = desc[kIOPSTypeKey as String] as? String
            if type != (kIOPSInternalBatteryType as String) { continue }

            let current = number(desc[kIOPSCurrentCapacityKey as String])
            let max = number(desc[kIOPSMaxCapacityKey as String])
            if let current, let max, max > 0 {
                reading.percent = Int((Double(current) / Double(max) * 100).rounded())
            } else if let current {
                reading.percent = current
            }

            reading.isCharging = flag(desc[kIOPSIsChargingKey as String])
            reading.isFullyCharged = flag(desc[kIOPSIsChargedKey as String])
            let state = desc[kIOPSPowerSourceStateKey as String] as? String
            reading.isPluggedIn = state == (kIOPSACPowerValue as String)
            reading.timeToEmpty = minutes(desc[kIOPSTimeToEmptyKey as String])
            reading.timeToFull = minutes(desc[kIOPSTimeToFullChargeKey as String])
            return
        }
    }

    private static func applyRegistry(to reading: inout HardwareReading) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }

        let props = properties(of: service)
        if let serial = props["Serial"] as? String, !serial.isEmpty {
            reading.serial = serial
        }
        if let cycles = integer(props["CycleCount"]) {
            reading.cycleCount = cycles
        }
        if let milliamps = integer(props["Amperage"]) {
            reading.milliamps = milliamps
        }
        if let millivolts = integer(props["Voltage"] ?? props["AppleRawBatteryVoltage"]) {
            reading.millivolts = millivolts
        }
        if props["ExternalConnected"] != nil {
            reading.isPluggedIn = flag(props["ExternalConnected"]) || reading.isPluggedIn
        }
        if props["IsCharging"] != nil, !reading.isCharging {
            reading.isCharging = flag(props["IsCharging"])
        }
        if props["FullyCharged"] != nil {
            reading.isFullyCharged = reading.isFullyCharged || flag(props["FullyCharged"])
        }
        if reading.timeToEmpty == nil {
            reading.timeToEmpty = minutes(props["AvgTimeToEmpty"] ?? props["TimeRemaining"])
        }
        if reading.timeToFull == nil {
            reading.timeToFull = minutes(props["AvgTimeToFull"])
        }

        if let data = props["BatteryData"] as? [String: Any] {
            applyCapacities(data, to: &reading)
        }

        var temperatures: [Double] = []
        collectTemperatures(in: props, into: &temperatures)
        for child in descendantProperties(of: service) {
            collectTemperatures(in: child, into: &temperatures)
        }
        if !temperatures.isEmpty {
            reading.temperatureC = temperatures.reduce(0, +) / Double(temperatures.count)
        }
    }

    private static func applyCapacities(_ data: [String: Any], to reading: inout HardwareReading) {
        reading.currentMah = integer(data["AppleRawCurrentCapacity"] ?? data["RemainingCapacity"]) ?? reading.currentMah
        reading.currentMaxMah = integer(data["NominalChargeCapacity"] ?? data["AppleRawMaxCapacity"] ?? data["FullChargeCapacity"])
        reading.originalMaxMah = integer(data["DesignCapacity"])
    }

    private static func collectTemperatures(in props: [String: Any], into temperatures: inout [Double]) {
        let candidates: [Any?] = [
            (props["BatteryData"] as? [String: Any])?["AlgoTemperature"],
            props["Temperature"],
        ]
        for candidate in candidates {
            guard let raw = integer(candidate), let celsius = BatteryMath.celsius(fromGasGauge: raw) else { continue }
            temperatures.append(celsius)
        }
    }

    private static func descendantProperties(of entry: io_registry_entry_t) -> [[String: Any]] {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var results: [[String: Any]] = []
        while case let child = IOIteratorNext(iterator), child != 0 {
            results.append(properties(of: child))
            results.append(contentsOf: descendantProperties(of: child))
            IOObjectRelease(child)
        }
        return results
    }

    private static func properties(of entry: io_registry_entry_t) -> [String: Any] {
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any]
        else { return [:] }
        return dict
    }

    private static func integer(_ any: Any?) -> Int? {
        guard let number = any as? NSNumber else { return nil }
        let unsigned = number.uint64Value
        if unsigned >= (1 << 63) {
            return Int(Int64(bitPattern: unsigned))
        }
        return Int(unsigned)
    }

    private static func number(_ any: Any?) -> Int? {
        integer(any)
    }

    private static func flag(_ any: Any?) -> Bool {
        guard let number = any as? NSNumber else { return false }
        return number.intValue != 0
    }

    /// Minutes from IOKit. Negative values and the 0xFFFF sentinel mean "still calculating".
    private static func minutes(_ any: Any?) -> TimeInterval? {
        guard let value = integer(any), value >= 0, value < 24 * 60 else { return nil }
        return TimeInterval(value * 60)
    }
}
