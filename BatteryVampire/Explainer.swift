import Foundation

/// Turns history numbers into one short, friendly sentence per app.
enum Explainer {
    /// `samples` are the history samples of the same time range.
    static func sentence(for app: AppSummary, lastHours hours: Double, fullBatteryJoules: Double,
                         samples: [HistorySample]) -> String {
        let amount = percentText(app.batteryPercent)
        let period = hours == 1 ? "in the last hour" : "in the last \(Int(hours)) hours"
        let charging = app.chargingShare >= Thresholds.mostlyChargingPercent ? " (while charging)" : ""

        if isStillUsingEnergyAfterUse(app, samples: samples, fullBatteryJoules: fullBatteryJoules) {
            return "\(app.name) is still using energy after you stopped using it\(charging)."
        }
        if app.backgroundShare >= Thresholds.mostlyBackgroundPercent {
            return "\(app.name) used \(amount) \(period), mostly in the background\(charging)."
        }
        return "\(app.name) used \(amount) of your battery \(period)\(charging)."
    }

    /// "about 4%", or "less than 1%" for small values.
    static func percentText(_ percent: Double) -> String {
        percent < 1 ? "less than 1%" : "about \(Int(percent.rounded()))%"
    }

    /// True when the app was in front earlier, has been in the background for a few minutes
    /// since then, and still used a noticeable bit of battery in those minutes.
    private static func isStillUsingEnergyAfterUse(_ app: AppSummary, samples: [HistorySample],
                                                   fullBatteryJoules: Double) -> Bool {
        guard fullBatteryJoules > 0 else { return false }
        let key = app.bundleID ?? app.name
        func isThisApp(_ record: AppRecord) -> Bool { (record.bundleID ?? record.name) == key }

        guard let lastFront = samples.lastIndex(where: { sample in
            sample.apps.contains { isThisApp($0) && $0.state == .foreground }
        }) else { return false }

        // One sample per minute, so N samples ≈ N minutes.
        let afterFront = samples[(lastFront + 1)...]
        guard afterFront.count >= Thresholds.stillUsingMinutes else { return false }

        let recentJoules = afterFront.suffix(Thresholds.stillUsingMinutes)
            .flatMap(\.apps)
            .filter(isThisApp)
            .reduce(0) { $0 + ($1.energyJoules ?? 0) }
        return recentJoules / fullBatteryJoules * 100 >= Thresholds.stillUsingMinBatteryPercent
    }
}
