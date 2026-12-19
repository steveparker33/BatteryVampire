import Foundation
import IOKit

/// A snapshot of the MacBook battery, read from IOKit ("AppleSmartBattery").
struct BatteryInfo {
    let fullCapacityMAh: Double  // what the battery holds when full today (gets lower as it ages)
    let voltageMV: Double
    let percent: Double          // 0–100, with decimals
    let isCharging: Bool
    let isPluggedIn: Bool
    /// What the whole Mac uses right now, in watts. nil when we can't tell for sure.
    let watts: Double?

    /// Energy of a full battery: mAh / 1000 * volts * 3600.
    var fullEnergyJoules: Double { fullCapacityMAh / 1000 * (voltageMV / 1000) * 3600 }
    var fullEnergyWh: Double { fullEnergyJoules / 3600 }
    var remainingWh: Double { fullEnergyWh * percent / 100 }

    /// Returns nil on Macs without a battery (Mac mini, iMac, Mac Studio…).
    static func read() -> BatteryInfo? {
        readProperties().flatMap(parse)
    }

    /// All AppleSmartBattery properties, or nil when there is no battery.
    static func readProperties() -> [String: Any]? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }

        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS else {
            return nil
        }
        return properties?.takeRetainedValue() as? [String: Any]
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

        // Amperage (mA) is negative while the battery drains. ioreg shows it as a huge unsigned
        // number (18446744073709550670 = -946), so always read the 64 bits as a signed number.
        func signed(_ key: String) -> Double? {
            ((dict[key] ?? batteryData[key]) as? NSNumber).map { Double($0.int64Value) }
        }

        let isPluggedIn = dict["ExternalConnected"] as? Bool ?? false
        let watts: Double?
        if isPluggedIn {
            // The charger powers the Mac, so the battery current says nothing about the Mac's use.
            // Apple Silicon reports the total in "PowerTelemetryData" → "SystemLoad" (mW). Intel: nil.
            let telemetry = dict["PowerTelemetryData"] as? [String: Any] ?? [:]
            watts = (telemetry["SystemLoad"] as? NSNumber).flatMap {
                systemLoadWatts(milliwatts: Double($0.int64Value))
            }
        } else {
            watts = (signed("InstantAmperage") ?? signed("Amperage")).flatMap {
                batteryWatts(voltageMV: voltage, amperageMA: $0)
            }
        }

        return BatteryInfo(fullCapacityMAh: fullMAh,
                           voltageMV: voltage,
                           percent: min(100, max(0, percent)),
                           isCharging: dict["IsCharging"] as? Bool ?? false,
                           isPluggedIn: isPluggedIn,
                           watts: watts)
    }

    /// Power taken from a draining battery: mV × mA / 1,000,000 = W.
    /// A charging or idle battery (amperage 0 or more) doesn't show what the Mac uses, so nil.
    static func batteryWatts(voltageMV: Double, amperageMA: Double) -> Double? {
        guard amperageMA < 0 else { return nil }
        return plausibleWatts(voltageMV * -amperageMA / 1_000_000)
    }

    /// "SystemLoad" from PowerTelemetryData, in mW → W.
    static func systemLoadWatts(milliwatts: Double) -> Double? {
        plausibleWatts(milliwatts / 1000)
    }

    /// No MacBook uses 0 W or 500 W or more. Better to show nothing than a wrong number.
    private static func plausibleWatts(_ watts: Double) -> Double? {
        watts > 0 && watts < 500 ? watts : nil
    }
}

/// How worn out the battery is. Changes slowly, so it is read only when the popup opens.
/// Not every Mac reports temperature or condition; those are nil when missing.
struct BatteryHealth: Equatable {
    let healthPercent: Double  // real max capacity ÷ design capacity × 100, at most 100
    let cycleCount: Int?
    let temperatureCelsius: Double?
    let condition: String?

    /// nil on Macs without a battery.
    static func read() -> BatteryHealth? {
        BatteryInfo.readProperties().flatMap(parse)
    }

    static func parse(_ dict: [String: Any]) -> BatteryHealth? {
        guard dict["BatteryInstalled"] as? Bool ?? true else { return nil }

        let batteryData = dict["BatteryData"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Double? {
            ((dict[key] ?? batteryData[key]) as? NSNumber)?.doubleValue
        }
        // Same rule as BatteryInfo: real mAh values are in the thousands; "MaxCapacity" is
        // only 100 (a percent) on Apple Silicon, so it is used only when it looks like mAh (Intel).
        func mAh(_ key: String) -> Double? {
            guard let value = number(key), value > 500 else { return nil }
            return value
        }

        guard let maxMAh = mAh("AppleRawMaxCapacity") ?? mAh("MaxCapacity"),
              let designMAh = mAh("DesignCapacity"),
              let health = healthPercent(maxMAh: maxMAh, designMAh: designMAh) else { return nil }

        return BatteryHealth(healthPercent: health,
                             cycleCount: number("CycleCount").map { Int($0) },
                             temperatureCelsius: number("Temperature").flatMap(celsius(centiCelsius:)),
                             condition: condition(dict))
    }

    /// A new battery can hold a bit more than its design capacity. Like macOS, show at most 100%.
    static func healthPercent(maxMAh: Double, designMAh: Double) -> Double? {
        guard maxMAh > 0, designMAh > 0 else { return nil }
        return min(100, maxMAh / designMAh * 100)
    }

    /// AppleSmartBattery "Temperature" is in hundredths of a degree: 3050 → 30.5 °C.
    /// Impossible values (below -20 °C or 90 °C and above) → nil.
    static func celsius(centiCelsius: Double) -> Double? {
        let celsius = centiCelsius / 100
        return celsius > -20 && celsius < 90 ? celsius : nil
    }

    /// Text like "Normal" if the Mac reports one. A permanent failure flag → "Service recommended".
    private static func condition(_ dict: [String: Any]) -> String? {
        if let text = dict["BatteryHealthCondition"] as? String, !text.isEmpty { return text }
        if let failure = dict["PermanentFailureStatus"] as? NSNumber, failure.intValue != 0 {
            return "Service recommended"
        }
        return nil
    }
}
