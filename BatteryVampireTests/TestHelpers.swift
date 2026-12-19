import Foundation
@testable import BatteryVampire

/// A pretend 100 Wh battery, so 1% of the battery = 3600 J.
let fullBatteryJoules: Double = 100 * 3600
let onePercent: Double = fullBatteryJoules / 100

func record(_ name: String, joules: Double, _ state: AppState = .background) -> AppRecord {
    AppRecord(name: name, bundleID: "test.\(name)", cpuSeconds: 1, energyJoules: joules, state: state)
}

/// One fake sample, `minute` minutes after a fixed start time.
func sample(minute: Int, power: PowerSource = .battery, battery: Double? = nil,
            _ apps: [AppRecord]) -> HistorySample {
    HistorySample(time: Date(timeIntervalSince1970: 1_000_000).addingTimeInterval(Double(minute) * 60),
                  power: power, batteryPercent: battery, apps: apps)
}

func summary(_ name: String, battery: Double, background: Double = 0, charging: Double = 0) -> AppSummary {
    AppSummary(name: name, bundleID: "test.\(name)", energyJoules: battery * onePercent, cpuSeconds: 1,
               batteryPercent: battery, backgroundShare: background, chargingShare: charging)
}

func isClose(_ a: Double, _ b: Double, within tolerance: Double = 0.01) -> Bool {
    abs(a - b) <= tolerance
}
