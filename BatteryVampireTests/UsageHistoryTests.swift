import Foundation
import Testing
@testable import BatteryVampire

struct UsageHistoryTests {
    @Test func batteryPercentIsAppEnergyDividedByFullBattery() throws {
        // Chrome uses 1% per minute for 4 minutes = 4% of the battery.
        let samples = (0..<4).map { sample(minute: $0, [record("Chrome", joules: onePercent, .foreground)]) }
        let chrome = try #require(UsageHistory.summarize(samples, fullBatteryJoules: fullBatteryJoules).first)
        #expect(isClose(chrome.batteryPercent, 4))
    }

    @Test func backgroundAndChargingShares() throws {
        let samples = [
            sample(minute: 0, power: .charging, [record("Slack", joules: 1000, .foreground)]),
            sample(minute: 1, power: .battery, [record("Slack", joules: 3000, .background)]),
        ]
        let slack = try #require(UsageHistory.summarize(samples, fullBatteryJoules: fullBatteryJoules).first)
        #expect(isClose(slack.backgroundShare, 75))
        #expect(isClose(slack.chargingShare, 25))
        #expect(isClose(slack.backgroundBatteryPercent, 4000 / onePercent * 0.75))
    }

    @Test func biggestUserComesFirst() {
        let samples = [sample(minute: 0, [record("Small", joules: 10), record("Big", joules: 500),
                                         record("Medium", joules: 100)])]
        let names = UsageHistory.summarize(samples, fullBatteryJoules: fullBatteryJoules).map(\.name)
        #expect(names == ["Big", "Medium", "Small"])
    }

    @Test func noBatteryMeansZeroPercent() throws {
        let samples = [sample(minute: 0, [record("Chrome", joules: 5000)])]
        let chrome = try #require(UsageHistory.summarize(samples, fullBatteryJoules: 0).first)
        #expect(chrome.batteryPercent == 0)
    }

    @Test func batteryDropOnBattery() {
        let samples = [80.0, 79.5, 78.0].enumerated().map { sample(minute: $0, battery: $1, []) }
        #expect(UsageHistory.batteryDrop(in: samples) == 2)
    }

    @Test func batteryDropIgnoresTimeOnTheCharger() {
        let samples = [
            sample(minute: 0, power: .battery, battery: 80, []),
            sample(minute: 1, power: .battery, battery: 79, []),   // -1
            sample(minute: 2, power: .charging, battery: 85, []),  // charging: ignored
            sample(minute: 3, power: .battery, battery: 84, []),   // after charging: ignored
            sample(minute: 4, power: .battery, battery: 83, []),   // -1
        ]
        #expect(UsageHistory.batteryDrop(in: samples) == 2)
    }

    @Test func batteryDropNeverGoesNegative() {
        let samples = [80.0, 80.2, 79.2].enumerated().map { sample(minute: $0, battery: $1, []) }
        #expect(UsageHistory.batteryDrop(in: samples) == 1)
    }

    @Test func noBatteryDropWithoutBatterySamples() {
        let charging = [sample(minute: 0, power: .charging, battery: 50, []),
                        sample(minute: 1, power: .charging, battery: 51, [])]
        #expect(UsageHistory.batteryDrop(in: charging) == nil)

        let oldSamples = [sample(minute: 0, []), sample(minute: 1, [])]  // saved before battery % existed
        #expect(UsageHistory.batteryDrop(in: oldSamples) == nil)
    }

    @Test func samplesOlderThanSixHoursAreDeleted() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func at(minutesAgo: Double) -> HistorySample {
            HistorySample(time: now.addingTimeInterval(-minutesAgo * 60), power: .battery, batteryPercent: nil, apps: [])
        }
        let samples = [at(minutesAgo: 7 * 60), at(minutesAgo: 6 * 60 + 1), at(minutesAgo: 6 * 60 - 1), at(minutesAgo: 0)]
        let kept = UsageHistory.removingOld(samples, now: now)
        #expect(kept.map(\.time) == [samples[2].time, samples[3].time])
    }

    /// History files saved before "batteryPercent" existed must still load.
    @Test func oldHistoryFileStillLoads() throws {
        let json = #"[{"time":"2026-12-19T15:00:00Z","power":"battery","apps":[]}]"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let samples = try decoder.decode([HistorySample].self, from: Data(json.utf8))
        #expect(samples.count == 1)
        #expect(samples[0].batteryPercent == nil)
        #expect(samples[0].watts == nil)
    }

    /// Watts are saved with each sample and survive a save + load.
    @Test func wattsAreSavedInHistory() throws {
        let saved = HistorySample(time: Date(timeIntervalSince1970: 1_000_000), power: .battery,
                                  batteryPercent: 80, watts: 12.3, apps: [])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded = try decoder.decode(HistorySample.self, from: encoder.encode(saved))
        #expect(loaded.watts == 12.3)
    }
}
