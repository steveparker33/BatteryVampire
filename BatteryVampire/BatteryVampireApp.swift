import SwiftUI

@main
struct BatteryVampireApp: App {
    init() {
        // Load saved history and start tracking the frontmost app, then start measuring.
        UsageHistory.shared.start()
        UsageSampler.shared.start()
        KnownApps.shared.start()
        MenuBarIcon.shared.update()
    }

    var body: some Scene {
        MenuBarExtra {
            ContentView()
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)
    }
}

/// Decides which icon the menu bar shows. Updated after every sample (once a minute).
@Observable
final class MenuBarIcon {
    static let shared = MenuBarIcon()

    private(set) var showsWarning = false

    /// Warning when one app used more than a few % of the battery in the last hour while in the background.
    func update() {
        showsWarning = Self.shouldWarn(UsageHistory.shared.topApps(lastHours: 1))
    }

    static func shouldWarn(_ apps: [AppSummary]) -> Bool {
        apps.contains { $0.backgroundBatteryPercent > Thresholds.warningBackgroundBatteryPercent }
    }
}

private struct MenuBarLabel: View {
    var body: some View {
        Image(systemName: MenuBarIcon.shared.showsWarning ? "exclamationmark.triangle.fill" : "battery.75percent")
            .accessibilityLabel("Battery Vampire")
    }
}
