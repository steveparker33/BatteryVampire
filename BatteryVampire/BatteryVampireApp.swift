import SwiftUI

@main
struct BatteryVampireApp: App {
    var body: some Scene {
        MenuBarExtra("Battery Vampire", systemImage: "battery.75percent") {
            ContentView()
        }
        .menuBarExtraStyle(.window)
    }
}
