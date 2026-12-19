import Foundation

/// All the numbers that decide what Battery Vampire shows. Tune them here.
/// "Battery %" always means a real share of a full battery.
enum Thresholds {
    /// Show an app in the list only if it used at least this much battery (%) in the selected time range.
    static let minBatteryPercentToShow: Double = 1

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
}
