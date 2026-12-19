import Foundation
import Testing
@testable import BatteryVampire

struct TipsTests {
    private let slackKnownApp = KnownApp(bundleId: "test.Slack", name: "Slack", problem: "p", tip: "Quit Slack when you don't need it.")

    /// Slack in front at minute 0, then only in the background until `minutes`, using `percentPerHour`.
    private func slackIdle(minutes: Int, percentPerHour: Double = 2) -> [HistorySample] {
        let perMinute = percentPerHour / 60 * onePercent
        return [sample(minute: 0, [record("Slack", joules: 100, .foreground)])]
            + (1...minutes).map { sample(minute: $0, [record("Slack", joules: perMinute, .background)]) }
    }

    private func idleTip(_ history: [HistorySample]) -> String? {
        Explainer.idleTip(for: summary("Slack", battery: 2), history: history, fullBatteryJoules: fullBatteryJoules)
    }

    // MARK: - "You haven't used Slack for 2 hours…"

    @Test func idleTipAfterTwoHours() {
        #expect(idleTip(slackIdle(minutes: 120)) == "You haven't used Slack for 2 hours, but it's still using energy.")
    }

    @Test func idleTipAfterOneHour() {
        let minutes = Int(Thresholds.idleTipMinutes)
        #expect(idleTip(slackIdle(minutes: minutes)) == "You haven't used Slack for an hour, but it's still using energy.")
    }

    @Test func noIdleTipWhenUsedRecently() {
        #expect(idleTip(slackIdle(minutes: Int(Thresholds.idleTipMinutes) - 1)) == nil)
    }

    @Test func noIdleTipWhenEnergyIsTiny() {
        let tooLittle = Thresholds.idleTipMinBatteryPercent / 2
        #expect(idleTip(slackIdle(minutes: 120, percentPerHour: tooLittle)) == nil)
    }

    /// The app used energy earlier, but is not in the last few samples anymore (it was quit).
    @Test func noIdleTipAfterTheAppWasQuit() {
        let history = slackIdle(minutes: 90)
            + (91...100).map { sample(minute: $0, [record("Other", joules: 10)]) }
        #expect(idleTip(history) == nil)
    }

    /// Never in front during the whole saved history: counts from the first sample.
    @Test func idleTipWhenNeverInFront() {
        let history = (0...150).map { sample(minute: $0, [record("Slack", joules: onePercent / 30, .background)]) }
        #expect(idleTip(history) == "You haven't used Slack for 2 hours, but it's still using energy.")
    }

    @Test func noIdleTipWithoutBatteryOrHistory() {
        #expect(Explainer.idleTip(for: summary("Slack", battery: 2), history: slackIdle(minutes: 120),
                                  fullBatteryJoules: 0) == nil)
        #expect(idleTip([]) == nil)
    }

    // MARK: - One tip per app, known-app tip first

    @Test func knownAppTipComesFirst() {
        let tip = Explainer.tip(for: summary("Slack", battery: 2), knownApp: slackKnownApp,
                                history: slackIdle(minutes: 120), fullBatteryJoules: fullBatteryJoules)
        #expect(tip == "Quit Slack when you don't need it.")
    }

    @Test func smartTipWhenNotAKnownApp() {
        let tip = Explainer.tip(for: summary("Slack", battery: 2), knownApp: nil,
                                history: slackIdle(minutes: 120), fullBatteryJoules: fullBatteryJoules)
        #expect(tip == "You haven't used Slack for 2 hours, but it's still using energy.")
    }

    @Test func noTipAtAll() {
        let tip = Explainer.tip(for: summary("Slack", battery: 2), knownApp: nil,
                                history: slackIdle(minutes: 10), fullBatteryJoules: fullBatteryJoules)
        #expect(tip == nil)
    }

    // MARK: - "Your battery is dropping faster than usual right now."

    /// One sample per minute from `start`, battery going down `perMinute` % each minute.
    private func battery(from start: Int, minutes: Int, startPercent: Double, perMinute: Double,
                         power: PowerSource = .battery) -> [HistorySample] {
        (0..<minutes).map { sample(minute: start + $0, power: power,
                                   battery: startPercent - Double($0) * perMinute, []) }
    }

    /// About an hour on battery at the usual speed, then the last 20 minutes at the recent speed.
    private func history(usualPerMinute: Double = 0.1, recentPerMinute: Double,
                         recentPower: PowerSource = .battery) -> [HistorySample] {
        battery(from: 0, minutes: 65, startPercent: 90, perMinute: usualPerMinute)
            + battery(from: 65, minutes: 21, startPercent: 80, perMinute: recentPerMinute, power: recentPower)
    }

    @Test func batteryTipWhenDroppingFast() {
        // 6%/hour before, 30%/hour now.
        #expect(Explainer.batteryTip(history: history(recentPerMinute: 0.5))
                == "Your battery is dropping faster than usual right now.")
    }

    @Test func noBatteryTipAtTheUsualSpeed() {
        // 18%/hour the whole time: fast, but not faster than usual.
        #expect(Explainer.batteryTip(history: history(usualPerMinute: 0.3, recentPerMinute: 0.3)) == nil)
    }

    @Test func noBatteryTipWhenCharging() {
        #expect(Explainer.batteryTip(history: history(recentPerMinute: 0.5, recentPower: .charging)) == nil)
    }

    @Test func noBatteryTipWithoutEnoughHistory() {
        let short = battery(from: 0, minutes: 30, startPercent: 90, perMinute: 0.5)
        #expect(Explainer.batteryTip(history: short) == nil)
        #expect(Explainer.batteryTip(history: []) == nil)
    }

    /// 5 times faster, but still a very slow drop overall: no tip.
    @Test func noBatteryTipForTinyDrops() {
        #expect(Explainer.batteryTip(history: history(usualPerMinute: 0.01, recentPerMinute: 0.05)) == nil)  // 3%/hour
    }

    @Test func drainRateSkipsSleep() throws {
        // 10 minutes at 0.2%/min, then the Mac sleeps for 2 hours, then 10 more minutes.
        let history = battery(from: 0, minutes: 11, startPercent: 90, perMinute: 0.2)
            + battery(from: 130, minutes: 11, startPercent: 87, perMinute: 0.2)
        let rate = try #require(UsageHistory.drainRate(in: history, minMinutes: 15))
        #expect(isClose(rate, 12))  // 0.2% per minute = 12% per hour
        #expect(UsageHistory.drainRate(in: history, minMinutes: 30) == nil)  // only 20 min on battery
    }
}
