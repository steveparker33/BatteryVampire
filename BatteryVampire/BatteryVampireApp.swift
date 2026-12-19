import SwiftUI

@main
struct BatteryVampireApp: App {
    init() {
        // Start measuring app energy/CPU as soon as the app launches.
        UsageSampler.shared.start()
    }

    var body: some Scene {
        MenuBarExtra("Battery Vampire", systemImage: "battery.75percent") {
            ContentView()
        }
        .menuBarExtraStyle(.window)
    }
}
