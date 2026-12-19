import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// One app in the popup list.
private struct VampireRow: Identifiable {
    let id: String
    let name: String
    let sentence: String
    let tip: String?
    let icon: NSImage
    let runningApp: NSRunningApplication?  // nil = no Quit button
}

struct ContentView: View {
    @State private var hours: Double = 1
    @State private var rows: [VampireRow] = []
    @State private var isCollecting = true
    @State private var hasBattery = true
    @State private var powerCard: PowerCard?
    @State private var dropText: String?
    @State private var batteryTip: String?
    @State private var updatedText = ""
    @State private var health: BatteryHealth?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Battery Vampire").font(.headline)
                Spacer()
                Picker("Time range", selection: $hours) {
                    Text("Last 1h").tag(1.0)
                    Text("Last 3h").tag(3.0)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }

            if let powerCard {
                powerCard
            }
            if let dropText {
                Text(dropText).font(.callout).foregroundStyle(.secondary)
            }
            if let batteryTip {
                tipView(batteryTip)
            }

            Divider()

            if !hasBattery {
                message("This Mac has no battery, so there is nothing to measure.")
            } else if isCollecting {
                message("Collecting data… check back in a few minutes.")
            } else if rows.isEmpty {
                message("No vampires found. Your battery is safe 🧄")
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(rows) { row in rowView(row) }
                }
            }

            if let health {
                HealthCard(health: health)
            }

            Divider()

            HStack {
                Text(updatedText).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Quit Battery Vampire") {
                    NSApplication.shared.terminate(nil)
                }
            }
        }
        .padding()
        .frame(width: 340)
        // Refresh when the popup opens (no timer).
        .onAppear(perform: popupOpened)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            popupOpened()
        }
        .onChange(of: hours) { refresh() }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 16)
    }

    private func rowView(_ row: VampireRow) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(nsImage: row.icon)
                .resizable()
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).fontWeight(.semibold)
                Text(row.sentence)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let tip = row.tip {
                    tipView(tip)
                }
            }
            Spacer(minLength: 0)
            if let app = row.runningApp {
                Button("Quit") {
                    AppQuitter.confirmAndQuit(app) { refresh() }
                }
                .controlSize(.small)
            }
        }
    }

    /// Small grey tip text with a light bulb.
    private func tipView(_ text: String) -> some View {
        Label(text, systemImage: "lightbulb")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Data

    /// Battery health changes very slowly, so it is read only here, not on every refresh.
    private func popupOpened() {
        health = BatteryHealth.read()
        refresh()
    }

    private func refresh() {
        let history = UsageHistory.shared
        let battery = BatteryInfo.read()
        let fullBatteryJoules = battery?.fullEnergyJoules ?? 0
        let samples = history.samples(lastHours: hours)
        hasBattery = battery != nil
        powerCard = battery.flatMap { battery in
            battery.watts.map { watts in
                PowerCard(watts: watts,
                          level: .from(watts: watts, fullBatteryWh: battery.fullEnergyWh),
                          sentence: PowerCard.sentence(watts: watts, remainingWh: battery.remainingWh,
                                                       isCharging: battery.isCharging,
                                                       isPluggedIn: battery.isPluggedIn),
                          points: PowerCard.sparklinePoints(samples: history.samples, now: Date(),
                                                            currentWatts: watts))
            }
        }
        isCollecting = samples.count < Thresholds.minimumSamples
        KnownApps.shared.updateIfNeeded()  // downloads at most once per day

        // Only while on battery: how much the battery really went down.
        if let battery, !battery.isPluggedIn, let drop = UsageHistory.batteryDrop(in: samples) {
            dropText = Self.dropText(drop: drop, hours: hours)
            batteryTip = Explainer.batteryTip(history: history.samples)
        } else {
            dropText = nil
            batteryTip = nil
        }

        let apps = UsageHistory.summarize(samples, fullBatteryJoules: fullBatteryJoules)
        rows = Self.appsToShow(apps).map { app in
            VampireRow(id: app.bundleID ?? app.name,
                       name: app.name,
                       sentence: Explainer.sentence(for: app, lastHours: hours,
                                                    fullBatteryJoules: fullBatteryJoules, samples: samples),
                       tip: Explainer.tip(for: app, knownApp: KnownApps.shared.entry(for: app.bundleID),
                                          history: history.samples, fullBatteryJoules: fullBatteryJoules),
                       icon: Self.icon(for: app),
                       runningApp: AppQuitter.quittableApp(bundleID: app.bundleID))
        }
        updatedText = Self.updatedText(since: history.samples.last?.time)
    }

    /// Apps that used enough battery to be listed, biggest first.
    static func appsToShow(_ apps: [AppSummary]) -> [AppSummary] {
        Array(apps.filter { $0.batteryPercent >= Thresholds.minBatteryPercentToShow }
                  .prefix(Thresholds.maxAppsShown))
    }

    static func dropText(drop: Double, hours: Double) -> String {
        let period = hours == 1 ? "in the last hour" : "in the last \(Int(hours)) hours"
        let amount = drop < 1 ? "less than 1%" : "\(Int(drop.rounded()))%"
        return "Battery dropped \(amount) \(period)"
    }
    private static func icon(for app: AppSummary) -> NSImage {
        if let bundleID = app.bundleID {
            if let icon = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.icon {
                return icon
            }
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
        }
        return NSWorkspace.shared.icon(for: .application)  // generic app icon
    }

    static func updatedText(since time: Date?, now: Date = Date()) -> String {
        guard let time else { return "Not updated yet" }
        let minutes = Int(now.timeIntervalSince(time) / 60)
        switch minutes {
        case ..<1: return "Updated just now"
        case 1: return "Updated 1 min ago"
        case 2..<60: return "Updated \(minutes) min ago"
        default: return "Updated over an hour ago"
        }
    }
}
