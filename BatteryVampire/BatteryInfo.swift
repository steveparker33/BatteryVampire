import Foundation
import IOKit

/// A snapshot of the MacBook battery, read from IOKit ("AppleSmartBattery").
struct BatteryInfo {
    let fullCapacityMAh: Double  // what the battery holds when full today (gets lower as it ages)
    let voltageMV: Double
    let percent: Double          // 0–100, with decimals
    let isCharging: Bool
    let isPluggedIn: Bool

    /// Energy of a full battery: mAh / 1000 * volts * 3600.
    var fullEnergyJoules: Double { fullCapacityMAh / 1000 * (voltageMV / 1000) * 3600 }
    var fullEnergyWh: Double { fullEnergyJoules / 3600 }

    /// Returns nil on Macs without a battery (Mac mini, iMac, Mac Studio…).
    static func read() -> BatteryInfo? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }

        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = properties?.takeRetainedValue() as? [String: Any] else { return nil }
        return parse(dict)
    }

    /// Turns the AppleSmartBattery properties into a BatteryInfo. nil if something important is missing.
    static func parse(_ dict: [String: Any]) -> BatteryInfo? {
        guard dict["BatteryInstalled"] as? Bool ?? true else { return nil }

        // On Apple Silicon the mAh values are inside "BatteryData"; on Intel they are at the top level.
        let batteryData = dict["BatteryData"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Double? {
            ((dict[key] ?? batteryData[key]) as? NSNumber)?.doubleValue
        }
        // Real mAh values are in the thousands. "MaxCapacity" is just 100 (a percent) on Apple Silicon.
        func mAh(_ key: String) -> Double? {
            guard let value = number(key), value > 500 else { return nil }
            return value
        }

        guard let fullMAh = mAh("AppleRawMaxCapacity") ?? mAh("FullChargeCapacity")
                ?? mAh("NominalChargeCapacity") ?? mAh("MaxCapacity") ?? mAh("DesignCapacity"),
              let voltage = number("Voltage") ?? number("AppleRawBatteryVoltage"), voltage > 0 else {
            return nil
        }

        // Prefer raw mAh for a precise %; otherwise CurrentCapacity / MaxCapacity (works for % and mAh).
        let percent: Double
        if let currentMAh = mAh("AppleRawCurrentCapacity") ?? mAh("RemainingCapacity") {
            percent = currentMAh / fullMAh * 100
        } else if let current = number("CurrentCapacity"), let max = number("MaxCapacity"), max > 0 {
            percent = current / max * 100
        } else {
            return nil
        }

        return BatteryInfo(fullCapacityMAh: fullMAh,
                           voltageMV: voltage,
                           percent: min(100, max(0, percent)),
                           isCharging: dict["IsCharging"] as? Bool ?? false,
                           isPluggedIn: dict["ExternalConnected"] as? Bool ?? false)
    }
}
