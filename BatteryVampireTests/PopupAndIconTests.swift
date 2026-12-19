import Foundation
import Testing
@testable import BatteryVampire

struct PopupAndIconTests {
    private let minimum = Thresholds.minBatteryPercentToShow
    private let warning = Thresholds.warningBackgroundBatteryPercent

    @Test func onlyAppsAboveTheMinimumAreShown() {
        let apps = [summary("Big", battery: minimum + 3),
                    summary("JustEnough", battery: minimum),
                    summary("TooSmall", battery: minimum - 0.1)]
        #expect(ContentView.appsToShow(apps).map(\.name) == ["Big", "JustEnough"])
    }

    @Test func noAppsMeansEmptyList() {
        let apps = [summary("A", battery: minimum / 2), summary("B", battery: 0)]
        #expect(ContentView.appsToShow(apps).isEmpty)  // → "No vampires found 🧄"
    }

    @Test func atMostMaxAppsShown() {
        let apps = (0..<10).map { summary("App\($0)", battery: minimum + 10 - Double($0)) }
        #expect(ContentView.appsToShow(apps).count == Thresholds.maxAppsShown)
    }

    @Test func warningIconOnlyForBigBackgroundUse() {
        // All in the background, just above / just below the warning level.
        #expect(MenuBarIcon.shouldWarn([summary("Slack", battery: warning + 0.5, background: 100)]))
        #expect(!MenuBarIcon.shouldWarn([summary("Slack", battery: warning - 0.5, background: 100)]))
        // Lots of energy, but in the foreground: no warning.
        #expect(!MenuBarIcon.shouldWarn([summary("Chrome", battery: warning * 5, background: 0)]))
        #expect(!MenuBarIcon.shouldWarn([]))
    }

    @Test func batteryDropText() {
        #expect(ContentView.dropText(drop: 7.2, hours: 1) == "Battery dropped 7% in the last hour")
        #expect(ContentView.dropText(drop: 0.4, hours: 3) == "Battery dropped less than 1% in the last 3 hours")
    }

    @Test func updatedText() {
        let now = Date()
        #expect(ContentView.updatedText(since: nil, now: now) == "Not updated yet")
        #expect(ContentView.updatedText(since: now.addingTimeInterval(-30), now: now) == "Updated just now")
        #expect(ContentView.updatedText(since: now.addingTimeInterval(-70), now: now) == "Updated 1 min ago")
        #expect(ContentView.updatedText(since: now.addingTimeInterval(-300), now: now) == "Updated 5 min ago")
        #expect(ContentView.updatedText(since: now.addingTimeInterval(-7200), now: now) == "Updated over an hour ago")
    }
}
