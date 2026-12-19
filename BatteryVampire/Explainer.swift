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

    // MARK: - Tips

    /// At most one tip for an app: the known-app tip first, otherwise a smart tip.
    /// `history` = all saved samples (up to 6 hours), oldest first.
    static func tip(for app: AppSummary, knownApp: KnownApp?, history: [HistorySample],
                    fullBatteryJoules: Double) -> String? {
        knownApp?.tip ?? idleTip(for: app, history: history, fullBatteryJoules: fullBatteryJoules)
    }

    /// "You haven't used Slack for 2 hours, but it's still using energy."
    /// Shown when the app hasn't been in front for an hour or more, but still used a noticeable
    /// bit of battery in the last hour (and is still showing up in the last few samples).
    static func idleTip(for app: AppSummary, history: [HistorySample], fullBatteryJoules: Double) -> String? {
        guard fullBatteryJoules > 0, let first = history.first, let now = history.last?.time else { return nil }
        let key = app.bundleID ?? app.name
        func isThisApp(_ record: AppRecord) -> Bool { (record.bundleID ?? record.name) == key }

        // Last time the app was in front. Never in front in the saved history = not used since it starts.
        let lastUsed = history.last { sample in
            sample.apps.contains { isThisApp($0) && $0.state == .foreground }
        }?.time ?? first.time
        let idleMinutes = now.timeIntervalSince(lastUsed) / 60
        guard idleMinutes >= Thresholds.idleTipMinutes else { return nil }

        let lastHourJoules = history.filter { now.timeIntervalSince($0.time) < 60 * 60 }
            .flatMap(\.apps)
            .filter(isThisApp)
            .reduce(0) { $0 + ($1.energyJoules ?? 0) }
        let stillRunning = history.suffix(Thresholds.stillUsingMinutes).contains { $0.apps.contains(where: isThisApp) }
        guard stillRunning, lastHourJoules / fullBatteryJoules * 100 >= Thresholds.idleTipMinBatteryPercent else {
            return nil
        }

        let hours = Int(idleMinutes / 60)
        let duration = hours == 1 ? "an hour" : "\(hours) hours"
        return "You haven't used \(app.name) for \(duration), but it's still using energy."
    }

    /// "Your battery is dropping faster than usual right now." Compares the last few minutes on battery
    /// with the time on battery before that (from the saved history).
    static func batteryTip(history: [HistorySample]) -> String? {
        guard let now = history.last?.time else { return nil }
        let recentStart = now.addingTimeInterval(-Thresholds.fastDrainRecentMinutes * 60)
        let recent = history.filter { $0.time >= recentStart }
        let before = history.filter { $0.time < recentStart }

        guard let recentRate = UsageHistory.drainRate(in: recent,
                                                      minMinutes: Thresholds.fastDrainMinRecentOnBatteryMinutes),
              let usualRate = UsageHistory.drainRate(in: before,
                                                     minMinutes: Thresholds.fastDrainMinUsualOnBatteryMinutes),
              recentRate >= Thresholds.fastDrainMinPercentPerHour,
              recentRate >= usualRate * Thresholds.fastDrainFactor else { return nil }
        return "Your battery is dropping faster than usual right now."
    }
}
