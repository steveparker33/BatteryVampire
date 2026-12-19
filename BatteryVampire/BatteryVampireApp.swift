import SwiftUI

@main
struct BatteryVampireApp: App {
    init() {
        // Load saved history and start tracking the frontmost app, then start measuring.
        UsageHistory.shared.start()
        UsageSampler.shared.start()
    }

    var body: some Scene {
        MenuBarExtra("Battery Vampire", systemImage: "battery.75percent") {
            ContentView()
        }
        .menuBarExtraStyle(.window)
    }
}
