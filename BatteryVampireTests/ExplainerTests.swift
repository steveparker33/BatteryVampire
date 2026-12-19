import Foundation
import Testing
@testable import BatteryVampire

struct ExplainerTests {
    private func sentence(_ samples: [HistorySample], hours: Double = 1) throws -> String {
        let app = try #require(UsageHistory.summarize(samples, fullBatteryJoules: fullBatteryJoules).first)
        return Explainer.sentence(for: app, lastHours: hours, fullBatteryJoules: fullBatteryJoules,
                                  samples: samples)
    }

    @Test func percentText() {
        #expect(Explainer.percentText(0.2) == "less than 1%")
        #expect(Explainer.percentText(0.99) == "less than 1%")
        #expect(Explainer.percentText(1) == "about 1%")
        #expect(Explainer.percentText(4.2) == "about 4%")
        #expect(Explainer.percentText(4.6) == "about 5%")
    }

    @Test func foregroundApp() throws {
        let samples = [sample(minute: 0, [record("Google Chrome", joules: 4 * onePercent, .foreground)])]
        #expect(try sentence(samples) == "Google Chrome used about 4% of your battery in the last hour.")
    }

    @Test func backgroundApp() throws {
        let samples = [sample(minute: 0, [record("Slack", joules: 2 * onePercent, .background)])]
        #expect(try sentence(samples, hours: 3) == "Slack used about 2% in the last 3 hours, mostly in the background.")
    }

    @Test func whileCharging() throws {
        let samples = [sample(minute: 0, power: .charging,
                              [record("Google Chrome", joules: 4 * onePercent, .foreground)])]
        #expect(try sentence(samples) == "Google Chrome used about 4% of your battery in the last hour (while charging).")
    }

    @Test func smallAmount() throws {
        let samples = [sample(minute: 0, [record("Notes", joules: 0.3 * onePercent, .foreground)])]
        #expect(try sentence(samples) == "Notes used less than 1% of your battery in the last hour.")
    }

    /// Used in front, then left in the background but still using a lot of energy.
    @Test func stillUsingEnergyAfterYouStopped() throws {
        let minutes = Thresholds.stillUsingMinutes
        let perMinute = Thresholds.stillUsingMinBatteryPercent * onePercent  // enough in total
        var samples = [sample(minute: 0, [record("Zoom", joules: 1000, .foreground)])]
        samples += (1...minutes).map { sample(minute: $0, [record("Zoom", joules: perMinute, .background)]) }
        #expect(try sentence(samples) == "Zoom is still using energy after you stopped using it.")
    }

    @Test func notStillUsingWhenBackgroundTimeIsShort() throws {
        var samples = [sample(minute: 0, [record("Zoom", joules: 1000, .foreground)])]
        samples += (1..<Thresholds.stillUsingMinutes).map {
            sample(minute: $0, [record("Zoom", joules: onePercent, .background)])
        }
        #expect(try !sentence(samples).contains("still using"))
    }

    @Test func notStillUsingWhenEnergyIsTiny() throws {
        var samples = [sample(minute: 0, [record("Zoom", joules: 1000, .foreground)])]
        samples += (1...Thresholds.stillUsingMinutes).map {
            sample(minute: $0, [record("Zoom", joules: 1, .background)])
        }
        #expect(try !sentence(samples).contains("still using"))
    }
}
