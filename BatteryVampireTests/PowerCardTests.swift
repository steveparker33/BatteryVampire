import Foundation
import Testing
@testable import BatteryVampire

struct PowerCardTests {
    private let calm = Thresholds.calmMaxBatteryPercentPerHour
    private let fast = Thresholds.drainingFastMinBatteryPercentPerHour

    /// Watts where `percentPerHour` is reached on a battery of `wh` Wh.
    private func watts(_ percentPerHour: Double, wh: Double) -> Double { wh * percentPerHour / 100 }

    // MARK: - Label

    @Test func levelAroundTheLimits() {
        let wh = 70.0
        #expect(PowerLevel.from(watts: watts(calm - 0.5, wh: wh), fullBatteryWh: wh) == .calm)
        #expect(PowerLevel.from(watts: watts(calm + 0.5, wh: wh), fullBatteryWh: wh) == .busy)
        #expect(PowerLevel.from(watts: watts(fast - 0.5, wh: wh), fullBatteryWh: wh) == .busy)
        #expect(PowerLevel.from(watts: watts(fast + 0.5, wh: wh), fullBatteryWh: wh) == .drainingFast)
        #expect(PowerLevel.from(watts: 0.3, fullBatteryWh: wh) == .calm)
    }

    /// The same watts are calmer on a big battery than on a small one.
    @Test func levelIsScaledToBatterySize() {
        let sameWatts = watts((calm + fast) / 2, wh: 50)  // "Busy" on a 50 Wh battery
        #expect(PowerLevel.from(watts: sameWatts, fullBatteryWh: 50) == .busy)
        #expect(PowerLevel.from(watts: sameWatts, fullBatteryWh: 100) == .calm)
        #expect(PowerLevel.from(watts: sameWatts, fullBatteryWh: 20) == .drainingFast)
    }

    @Test func levelWithoutBatterySizeDoesNotCrash() {
        #expect(PowerLevel.from(watts: 50, fullBatteryWh: 0) == .calm)
    }

    @Test func levelTitles() {
        #expect(PowerLevel.calm.title == "Calm")
        #expect(PowerLevel.busy.title == "Busy")
        #expect(PowerLevel.drainingFast.title == "Draining fast")
    }

    // MARK: - Big number

    @Test func wattsAreWholeNumbers() {
        #expect(PowerCard.wattsText(8.4) == "8")
        #expect(PowerCard.wattsText(8.5) == "9")
        #expect(PowerCard.wattsText(0.5) == "1")
        #expect(PowerCard.wattsText(0.3) == "<1")
    }

    // MARK: - Time left

    @Test func timeLeftOnBattery() {
        // 72 Wh left at 8 W = 9 hours.
        #expect(PowerCard.sentence(watts: 8, remainingWh: 72, isCharging: false, isPluggedIn: false)
                == "About 9 hours left at this rate")
        #expect(PowerCard.sentence(watts: 20, remainingWh: 10, isCharging: false, isPluggedIn: false)
                == "About 30 minutes left at this rate")
    }

    @Test func timeLeftRounding() {
        #expect(PowerCard.timeLeftText(hours: 1.4) == "About 1 hour left at this rate")
        #expect(PowerCard.timeLeftText(hours: 1.5) == "About 2 hours left at this rate")
        #expect(PowerCard.timeLeftText(hours: 0.99) == "About 1 hour left at this rate")  // not "60 minutes"
        #expect(PowerCard.timeLeftText(hours: 22.0 / 60) == "About 20 minutes left at this rate")
        #expect(PowerCard.timeLeftText(hours: 0.03) == "Less than 5 minutes left at this rate")
        #expect(PowerCard.timeLeftText(hours: 0) == "Less than 5 minutes left at this rate")
        #expect(PowerCard.timeLeftText(hours: 30) == "More than a day left at this rate")
    }

    @Test func noTimeLeftWhenPluggedIn() {
        #expect(PowerCard.sentence(watts: 8, remainingWh: 40, isCharging: true, isPluggedIn: true) == "Charging")
        #expect(PowerCard.sentence(watts: 8, remainingWh: 70, isCharging: false, isPluggedIn: true) == "Plugged in")
    }

    @Test func emptyBatteryDoesNotGoNegative() {
        #expect(PowerCard.sentence(watts: 10, remainingWh: -1, isCharging: false, isPluggedIn: false)
                == "Less than 5 minutes left at this rate")
    }

    // MARK: - Sparkline

    @Test func sparklineUsesLastHourAndEndsWithNow() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func at(minutesAgo: Double, watts: Double?) -> HistorySample {
            HistorySample(time: now.addingTimeInterval(-minutesAgo * 60), power: .battery,
                          batteryPercent: 50, watts: watts, apps: [])
        }
        let samples = [at(minutesAgo: 90, watts: 30),   // too old
                       at(minutesAgo: 30, watts: 10),
                       at(minutesAgo: 20, watts: nil),  // unknown watts: skipped, not 0
                       at(minutesAgo: 10, watts: 14)]
        let points = PowerCard.sparklinePoints(samples: samples, now: now, currentWatts: 12)
        #expect(points.map(\.watts) == [10, 14, 12])
        #expect(points.last?.time == now)
    }
}
