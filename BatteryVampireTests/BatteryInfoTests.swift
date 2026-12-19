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
    }
}
