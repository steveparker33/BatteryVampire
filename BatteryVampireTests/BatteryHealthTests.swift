import Foundation
import Testing
@testable import BatteryVampire

struct BatteryHealthTests {
    private let good = Thresholds.goodMinHealthPercent
    private let fair = Thresholds.fairMinHealthPercent

    // MARK: - Health %

    @Test func healthPercentMath() throws {
        #expect(isClose(try #require(BatteryHealth.healthPercent(maxMAh: 4000, designMAh: 5000)), 80))
        #expect(isClose(try #require(BatteryHealth.healthPercent(maxMAh: 6083, designMAh: 6249)), 97.34))
        // A new battery can hold a bit more than designed: never more than 100%.
        #expect(BatteryHealth.healthPercent(maxMAh: 6300, designMAh: 6249) == 100)
        #expect(BatteryHealth.healthPercent(maxMAh: 5000, designMAh: 0) == nil)
        #expect(BatteryHealth.healthPercent(maxMAh: 0, designMAh: 5000) == nil)
    }

    /// Apple Silicon: MaxCapacity is 100 (a percent) and must NOT be used as mAh.
    @Test func appleSiliconUsesRawMaxCapacity() throws {
        let health = try #require(BatteryHealth.parse([
            "BatteryInstalled": true,
            "MaxCapacity": 100,
            "CycleCount": 36,
            "BatteryData": ["AppleRawMaxCapacity": 6083, "DesignCapacity": 6249, "MaxCapacity": 100],
        ]))
        #expect(isClose(health.healthPercent, 97.34))
        #expect(health.cycleCount == 36)
        #expect(health.temperatureCelsius == nil)  // this Mac doesn't report it
        #expect(health.condition == nil)
    }

    /// Intel: mAh directly in MaxCapacity and DesignCapacity, plus temperature and a condition.
    @Test func intelBattery() throws {
        let health = try #require(BatteryHealth.parse([
            "MaxCapacity": 4500,
            "DesignCapacity": 5000,
            "CycleCount": 512,
            "Temperature": 3050,
            "BatteryHealthCondition": "Normal",
        ]))
        #expect(isClose(health.healthPercent, 90))
        #expect(health.cycleCount == 512)
        #expect(isClose(try #require(health.temperatureCelsius), 30.5))
        #expect(health.condition == "Normal")
    }

    @Test func permanentFailureMeansService() throws {
        let health = try #require(BatteryHealth.parse(["MaxCapacity": 4500, "DesignCapacity": 5000,
                                                       "PermanentFailureStatus": 1]))
        #expect(health.condition == "Service recommended")
        let fine = try #require(BatteryHealth.parse(["MaxCapacity": 4500, "DesignCapacity": 5000,
                                                     "PermanentFailureStatus": 0]))
        #expect(fine.condition == nil)
    }

    /// No battery or missing capacities → nil, so the whole section is hidden.
    @Test func noBatteryHidesHealth() {
        #expect(BatteryHealth.parse(["BatteryInstalled": false]) == nil)
        #expect(BatteryHealth.parse([:]) == nil)
        #expect(BatteryHealth.parse(["MaxCapacity": 100, "BatteryData": ["DesignCapacity": 6249]]) == nil)
        #expect(BatteryHealth.parse(["BatteryData": ["AppleRawMaxCapacity": 6083]]) == nil)
    }

    /// Reads this Mac's real battery. Desktop Macs have none, which is fine.
    @Test func realHealthLooksSensible() {
        guard let health = BatteryHealth.read() else { return }
        #expect(health.healthPercent > 20 && health.healthPercent <= 100)
        if let cycles = health.cycleCount {
            #expect(cycles >= 0 && cycles < 5000)
        }
    }

    // MARK: - Temperature

    @Test func temperatureIsHundredthsOfADegree() throws {
        #expect(isClose(try #require(BatteryHealth.celsius(centiCelsius: 3050)), 30.5))
        #expect(isClose(try #require(BatteryHealth.celsius(centiCelsius: 2215)), 22.15))
        #expect(BatteryHealth.celsius(centiCelsius: 30500) == nil)  // 305 °C: impossible
        #expect(BatteryHealth.celsius(centiCelsius: -5000) == nil)  // -50 °C: impossible
        #expect(HealthCard.temperatureText(30.5) == "31 °C")
        #expect(HealthCard.temperatureText(29.4) == "29 °C")
    }

    // MARK: - Labels

    @Test func labelsAtTheLimits() {
        #expect(HealthLevel.from(healthPercent: 100) == .good)
        #expect(HealthLevel.from(healthPercent: good) == .good)
        #expect(HealthLevel.from(healthPercent: good - 1) == .fair)
        #expect(HealthLevel.from(healthPercent: fair) == .fair)
        #expect(HealthLevel.from(healthPercent: fair - 1) == .replaceSoon)
        #expect(HealthLevel.from(healthPercent: 10) == .replaceSoon)
    }

    /// The label matches the rounded % the user sees: 79.6% shows "80%", so it must be "Good".
    @Test func labelMatchesShownPercent() {
        #expect(HealthCard.percentText(good - 0.4) == "\(Int(good))%")
        #expect(HealthLevel.from(healthPercent: good - 0.4) == .good)
        #expect(HealthLevel.from(healthPercent: good - 0.6) == .fair)
    }

    @Test func titlesAndSentences() {
        #expect(HealthLevel.good.title == "Good")
        #expect(HealthLevel.fair.title == "Fair")
        #expect(HealthLevel.replaceSoon.title == "Replace soon")
        #expect(HealthLevel.good.sentence == "Your battery is in good shape.")
        #expect(HealthLevel.replaceSoon.sentence == "Your battery is getting old. Consider a battery service.")
    }

    // MARK: - Details grid

    @Test func missingFactsAreLeftOut() {
        let onlyCycles = BatteryHealth(healthPercent: 97, cycleCount: 36, temperatureCelsius: nil, condition: nil)
        #expect(HealthCard.facts(onlyCycles) == [HealthFact(label: "Cycles", value: "36")])

        let all = BatteryHealth(healthPercent: 90, cycleCount: 512, temperatureCelsius: 30.5, condition: "Normal")
        #expect(HealthCard.facts(all).map(\.label) == ["Cycles", "Temperature", "Condition"])
    }
}
