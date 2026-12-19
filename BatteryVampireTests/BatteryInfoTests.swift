import Foundation
import Testing
@testable import BatteryVampire

struct BatteryInfoTests {
    /// Same shape as the real values on an Apple Silicon MacBook: MaxCapacity is a percent,
    /// the real mAh values are inside "BatteryData".
    @Test func appleSiliconBattery() throws {
        let info = try #require(BatteryInfo.parse([
            "BatteryInstalled": true,
            "MaxCapacity": 100,
            "CurrentCapacity": 98,
            "Voltage": 13036,
            "IsCharging": false,
            "ExternalConnected": false,
            "BatteryData": ["AppleRawMaxCapacity": 6065, "AppleRawCurrentCapacity": 5948],
        ]))
        #expect(info.fullCapacityMAh == 6065)  // not 100!
        #expect(isClose(info.percent, 5948.0 / 6065 * 100))
        #expect(isClose(info.fullEnergyJoules, 6.065 * 13.036 * 3600))
        #expect(isClose(info.fullEnergyWh, 79.06))
        #expect(!info.isCharging)
        #expect(!info.isPluggedIn)
    }

    /// Intel MacBooks report mAh directly in MaxCapacity / CurrentCapacity.
    @Test func intelBattery() throws {
        let info = try #require(BatteryInfo.parse([
            "MaxCapacity": 5000,
            "CurrentCapacity": 2500,
            "Voltage": 12000,
            "IsCharging": true,
            "ExternalConnected": true,
        ]))
        #expect(info.fullCapacityMAh == 5000)
        #expect(isClose(info.percent, 50))
        #expect(isClose(info.fullEnergyWh, 60))
        #expect(info.isCharging)
        #expect(info.isPluggedIn)
    }

    @Test func noBatteryIsHandledSafely() {
        #expect(BatteryInfo.parse(["BatteryInstalled": false]) == nil)
        #expect(BatteryInfo.parse([:]) == nil)
    }

    @Test func missingVoltageGivesNil() {
        #expect(BatteryInfo.parse(["BatteryData": ["AppleRawMaxCapacity": 6065,
                                                   "AppleRawCurrentCapacity": 5948]]) == nil)
    }

    /// Reads this Mac's real battery. Desktop Macs have none, which is fine.
    @Test func realBatteryLooksSensible() {
        guard let info = BatteryInfo.read() else { return }
        #expect(info.fullEnergyWh > 20 && info.fullEnergyWh < 200)
        #expect(info.percent >= 0 && info.percent <= 100)
        if let watts = info.watts {
            #expect(watts > 0 && watts < 500)
        }
    }

    // MARK: - Watts

    /// mV × mA / 1,000,000 = W. A draining battery has a negative amperage.
    @Test func batteryWattsUnitsAndSign() throws {
        #expect(isClose(try #require(BatteryInfo.batteryWatts(voltageMV: 12000, amperageMA: -1000)), 12))
        #expect(isClose(try #require(BatteryInfo.batteryWatts(voltageMV: 12775, amperageMA: -946)), 12.085))
        #expect(BatteryInfo.batteryWatts(voltageMV: 12000, amperageMA: 1500) == nil)  // charging
        #expect(BatteryInfo.batteryWatts(voltageMV: 12000, amperageMA: 0) == nil)
        #expect(BatteryInfo.batteryWatts(voltageMV: 12000, amperageMA: -50_000) == nil)  // 600 W: impossible
    }

    @Test func systemLoadIsMilliwatts() throws {
        #expect(isClose(try #require(BatteryInfo.systemLoadWatts(milliwatts: 11688)), 11.688))
        #expect(BatteryInfo.systemLoadWatts(milliwatts: 0) == nil)
        #expect(BatteryInfo.systemLoadWatts(milliwatts: -500) == nil)
    }

    private func appleSilicon(pluggedIn: Bool, extra: [String: Any]) -> [String: Any] {
        ["MaxCapacity": 100, "CurrentCapacity": 80, "Voltage": 12775, "ExternalConnected": pluggedIn,
         "BatteryData": ["AppleRawMaxCapacity": 6000, "AppleRawCurrentCapacity": 4800]]
            .merging(extra) { $1 }
    }

    /// ioreg shows -946 mA as 18446744073709550670. It must become -946, not a giant number.
    @Test func unsignedAmperageIsReadAsNegative() throws {
        let unsigned = NSNumber(value: UInt64(bitPattern: -946))
        let info = try #require(BatteryInfo.parse(appleSilicon(pluggedIn: false, extra: ["Amperage": unsigned])))
        #expect(isClose(try #require(info.watts), 12.775 * 0.946))
    }

    @Test func instantAmperageIsPreferred() throws {
        let info = try #require(BatteryInfo.parse(appleSilicon(pluggedIn: false,
                                                               extra: ["InstantAmperage": -2000, "Amperage": -1000])))
        #expect(isClose(try #require(info.watts), 25.55))
    }

    /// Plugged in: the battery current is NOT the Mac's use, so only SystemLoad counts.
    @Test func pluggedInUsesSystemLoad() throws {
        let telemetry: [String: Any] = ["SystemLoad": 8400, "SystemPowerIn": 30000, "BatteryPower": 21000]
        let info = try #require(BatteryInfo.parse(appleSilicon(pluggedIn: true,
                                                               extra: ["InstantAmperage": 1700,
                                                                       "PowerTelemetryData": telemetry])))
        #expect(isClose(try #require(info.watts), 8.4))
    }

    @Test func pluggedInWithoutTelemetryShowsNothing() throws {
        let noTelemetry = try #require(BatteryInfo.parse(appleSilicon(pluggedIn: true,
                                                                      extra: ["InstantAmperage": -500])))
        #expect(noTelemetry.watts == nil)
        let zeroLoad = try #require(BatteryInfo.parse(appleSilicon(pluggedIn: true,
                                                                   extra: ["PowerTelemetryData": ["SystemLoad": 0]])))
        #expect(zeroLoad.watts == nil)
    }

    @Test func noAmperageShowsNothing() throws {
        let info = try #require(BatteryInfo.parse(appleSilicon(pluggedIn: false, extra: [:])))
        #expect(info.watts == nil)
    }
}
