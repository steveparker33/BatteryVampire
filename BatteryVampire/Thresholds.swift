import Foundation

/// All the numbers that decide what Battery Vampire shows. Tune them here.
/// "Battery %" always means a real share of a full battery.
enum Thresholds {
    /// Show an app in the list only if it used at least this much battery (%) in the selected time range.
    /// DEBUG builds (⌘R in Xcode) use a tiny limit, so apps show up quickly while testing.
    /// Release builds use 1%, so real users only see apps that really matter.
    /// For the 1-week real-world test, set the DEBUG value to 1.0 too (see TESTING.md).
    #if DEBUG
    static let minBatteryPercentToShow: Double = 0.1
    #else
    static let minBatteryPercentToShow: Double = 1.0
    #endif

    /// Warning menu bar icon when one app used more than this much battery (%)
    /// in the last hour while in the background.
    static let warningBackgroundBatteryPercent: Double = 3

    /// Say "mostly in the background" when at least this % of an app's energy was used in the background.
    static let mostlyBackgroundPercent: Double = 60

    /// Add "(while charging)" when at least this % of an app's energy was used while plugged in.
    static let mostlyChargingPercent: Double = 50

    /// "Still using energy after you stopped using it": the app has been in the background
    /// for at least this many minutes and used at least this much battery (%) in those minutes.
    static let stillUsingMinutes = 5
    static let stillUsingMinBatteryPercent: Double = 0.2

    /// Show "Collecting data…" until there are this many samples (about one per minute).
    static let minimumSamples = 3

    /// Maximum number of apps in the popup list.
    static let maxAppsShown = 5

    /// Tip "You haven't used Slack for 2 hours, but it's still using energy.": the app was not in front
    /// for at least this many minutes, and used at least this much battery (%) in the last hour.
    static let idleTipMinutes: Double = 60
    static let idleTipMinBatteryPercent: Double = 0.5

    /// Tip "Your battery is dropping faster than usual right now.": the battery drop (% per hour) in the
    /// last `fastDrainRecentMinutes` is at least `fastDrainFactor` times the drop before that,
    /// and at least `fastDrainMinPercentPerHour`.
    static let fastDrainRecentMinutes: Double = 20
    static let fastDrainMinRecentOnBatteryMinutes: Double = 15  // need this much time on battery in the recent part
    static let fastDrainMinUsualOnBatteryMinutes: Double = 60   // and this much before it, to know what's "usual"
    static let fastDrainFactor: Double = 1.5
    static let fastDrainMinPercentPerHour: Double = 10

    /// Power card label, scaled to the battery size: watts ÷ full battery Wh × 100 = battery % per hour.
    /// Below `calm…` = "Calm" (10+ hours), from `drainingFast…` = "Draining fast" (under 4 hours),
    /// in between = "Busy". Example with a 70 Wh battery: Calm below 7 W, Draining fast from 17.5 W.
    static let calmMaxBatteryPercentPerHour: Double = 10
    static let drainingFastMinBatteryPercentPerHour: Double = 25

    /// Battery health label: from `good…` = "Good", from `fair…` = "Fair", below that = "Replace soon".
    static let goodMinHealthPercent: Double = 80
    static let fairMinHealthPercent: Double = 60
}
