import AppKit
import Foundation
import IOKit.ps

/// Was the Mac running on battery or plugged in when the sample was taken?
enum PowerSource: String, Codable {
    case battery
    case charging  // plugged in (also used for Macs without a battery)
}

/// Was the app the frontmost app for most of the minute?
enum AppState: String, Codable {
    case foreground
    case background
}

/// One app's usage during one sample interval (about 60 seconds).
struct AppRecord: Codable {
    let name: String
    let bundleID: String?
    let cpuSeconds: Double
    let energyJoules: Double?  // nil on macOS versions without energy data
    let state: AppState

    /// Energy if we have it, otherwise CPU time. Used for all the share calculations.
    var weight: Double { energyJoules ?? cpuSeconds }
}

/// Everything measured in one sample.
struct HistorySample: Codable {
    let time: Date
    let power: PowerSource
    let batteryPercent: Double?  // nil without a battery (and in samples saved before this was added)
    var watts: Double? = nil     // whole Mac's power use; nil when unknown (and in older samples)
    let apps: [AppRecord]
}

/// Totals for one app over a time range, ready for the UI.
struct AppSummary {
    let name: String
    let bundleID: String?
    let energyJoules: Double
    let cpuSeconds: Double
    let batteryPercent: Double   // app energy / full battery energy * 100 (0 without a battery)
    let backgroundShare: Double  // % of this app's energy used while in the background
    let chargingShare: Double    // % of this app's energy used while plugged in

    /// Battery % used while in the background.
    var backgroundBatteryPercent: Double { batteryPercent * backgroundShare / 100 }
}

/// Keeps the last 6 hours of samples in memory and in a small JSON file.
final class UsageHistory {
    static let shared = UsageHistory()

    private(set) var samples: [HistorySample] = []

    static let keepDuration: TimeInterval = 6 * 60 * 60
    private let saveInterval: TimeInterval = 5 * 60  // write to disk at most every 5 minutes
    private var lastSaveTime = Date()
    private var hasUnsavedChanges = false
    private var observers: [NSObjectProtocol] = []

    // Frontmost app tracking: how long each app (by PID) was in front since the last sample.
    private var frontPid: pid_t?
    private var frontSince = Date()
    private var foregroundSeconds: [pid_t: TimeInterval] = [:]

    private let fileURL: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("BatteryVampire/history.json")
    }()

    /// Call once at launch: loads the saved file and starts tracking the frontmost app.
    func start() {
        guard observers.isEmpty else { return }
        load()

        frontPid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        frontSince = Date()

        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                self.setFrontApp(NSWorkspace.shared.frontmostApplication?.processIdentifier)
            }
        })
        // While the screen is off, nothing is really "in front", so count that time as background.
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.setFrontApp(nil) }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                self.setFrontApp(NSWorkspace.shared.frontmostApplication?.processIdentifier)
            }
        })
        // Save unsaved samples when the app quits normally.
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                                object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.save() }
        })
    }

    /// Called by UsageSampler after each sample.
    func record(_ usages: [AppUsage], intervalSeconds: Double) {
        let foreground = takeForegroundTimes()

        let apps = usages.map { usage -> AppRecord in
            // "Foreground" = the app was in front for at least half of the interval.
            let inFront = (foreground[usage.pid] ?? 0) >= intervalSeconds / 2
            return AppRecord(name: usage.name,
                             bundleID: usage.bundleID,
                             cpuSeconds: usage.cpuSeconds,
                             energyJoules: usage.energyJoules,
                             state: inFront ? .foreground : .background)
        }
        let battery = BatteryInfo.read()
        samples.append(HistorySample(time: Date(), power: Self.currentPowerSource(),
                                     batteryPercent: battery?.percent, watts: battery?.watts, apps: apps))
        removeOldSamples()
        hasUnsavedChanges = true

        if Date().timeIntervalSince(lastSaveTime) >= saveInterval {
            save()
        }

        printSummary()
        MenuBarIcon.shared.update()
    }

    // MARK: - Functions for the UI

    /// Apps sorted by energy used in the last `hours`, biggest first.
    func topApps(lastHours hours: Double) -> [AppSummary] {
        Self.summarize(samples(lastHours: hours), fullBatteryJoules: BatteryInfo.read()?.fullEnergyJoules ?? 0)
    }

    /// Adds up each app over `samples`. Pure function, so it can be tested with fake samples.
    static func summarize(_ samples: [HistorySample], fullBatteryJoules: Double) -> [AppSummary] {
        var byApp: [String: (name: String, bundleID: String?, weight: Double, energy: Double,
                             cpu: Double, background: Double, charging: Double)] = [:]

        for sample in samples {
            for app in sample.apps {
                let key = app.bundleID ?? app.name
                var entry = byApp[key] ?? (app.name, app.bundleID, 0, 0, 0, 0, 0)
                entry.weight += app.weight
                entry.energy += app.energyJoules ?? 0
                entry.cpu += app.cpuSeconds
                if app.state == .background { entry.background += app.weight }
                if sample.power == .charging { entry.charging += app.weight }
                byApp[key] = entry
            }
        }

        return byApp.values
            .map { entry in
                AppSummary(name: entry.name,
                           bundleID: entry.bundleID,
                           energyJoules: entry.energy,
                           cpuSeconds: entry.cpu,
                           batteryPercent: fullBatteryJoules > 0 ? entry.energy / fullBatteryJoules * 100 : 0,
                           backgroundShare: entry.weight > 0 ? entry.background / entry.weight * 100 : 0,
                           chargingShare: entry.weight > 0 ? entry.charging / entry.weight * 100 : 0)
            }
            .sorted { ($0.energyJoules, $0.cpuSeconds) > ($1.energyJoules, $1.cpuSeconds) }
    }

    /// Real battery % this app used in the last `hours`. `app` is a bundle ID or name.
    func batteryPercent(_ app: String, lastHours hours: Double) -> Double {
        summary(for: app, lastHours: hours)?.batteryPercent ?? 0
    }

    /// How many battery % really went down in the last `hours`, counting only time on battery.
    /// nil when there are not at least two samples on battery.
    func batteryDrop(lastHours hours: Double) -> Double? {
        Self.batteryDrop(in: samples(lastHours: hours))
    }

    static func batteryDrop(in recent: [HistorySample]) -> Double? {
        var drop: Double = 0
        var foundPair = false
        for (old, new) in zip(recent, recent.dropFirst()) {
            guard old.power == .battery, new.power == .battery,
                  let oldPercent = old.batteryPercent, let newPercent = new.batteryPercent else { continue }
            drop += max(0, oldPercent - newPercent)
            foundPair = true
        }
        return foundPair ? drop : nil
    }

    /// Battery % lost per hour while on battery, or nil with less than `minMinutes` on battery.
    /// Gaps longer than 3 minutes between samples (for example sleep) are skipped.
    static func drainRate(in samples: [HistorySample], minMinutes: Double) -> Double? {
        var drop: Double = 0
        var seconds: TimeInterval = 0
        for (old, new) in zip(samples, samples.dropFirst()) {
            let gap = new.time.timeIntervalSince(old.time)
            guard gap > 0, gap <= 3 * 60, old.power == .battery, new.power == .battery,
                  let oldPercent = old.batteryPercent, let newPercent = new.batteryPercent else { continue }
            drop += max(0, oldPercent - newPercent)
            seconds += gap
        }
        guard seconds > 0, seconds >= minMinutes * 60 else { return nil }
        return drop / seconds * 60 * 60
    }

    /// Energy (J) used by all measured apps together in the last `hours`.
    func totalAppEnergy(lastHours hours: Double) -> Double {
        samples(lastHours: hours).reduce(0) { total, sample in
            total + sample.apps.reduce(0) { $0 + ($1.energyJoules ?? 0) }
        }
    }

    /// % of this app's own energy that was used while it was in the background.
    func backgroundShare(_ app: String, lastHours hours: Double) -> Double {
        summary(for: app, lastHours: hours)?.backgroundShare ?? 0
    }

    // MARK: - Helpers

    private func summary(for app: String, lastHours hours: Double) -> AppSummary? {
        topApps(lastHours: hours).first { $0.bundleID == app || $0.name == app }
    }

    func samples(lastHours hours: Double) -> [HistorySample] {
        let cutoff = Date().addingTimeInterval(-hours * 60 * 60)
        return samples.filter { $0.time >= cutoff }
    }

    private func removeOldSamples() {
        samples = Self.removingOld(samples, now: Date())
    }

    /// Keeps only samples from the last 6 hours. Pure function, so it can be tested.
    static func removingOld(_ samples: [HistorySample], now: Date) -> [HistorySample] {
        let cutoff = now.addingTimeInterval(-keepDuration)
        return samples.filter { $0.time >= cutoff }
    }

    /// Test output for the Xcode console.
    private func printSummary() {
        for app in topApps(lastHours: 1).prefix(3) {
            let battery = String(format: "%.2f", app.batteryPercent)
            let background = String(format: "%.0f", app.backgroundShare)
            print("Last 1h: \(app.name) \(battery)% of battery (\(background)% in background)")
        }

        // Sanity check: apps' energy vs. the real battery drop.
        // App energy is usually LOWER, because the screen and macOS itself also use power.
        guard let battery = BatteryInfo.read() else {
            print("Sanity check: no battery found")
            return
        }
        let appJoules = totalAppEnergy(lastHours: 1)
        let appPercent = appJoules / battery.fullEnergyJoules * 100
        let drop = batteryDrop(lastHours: 1).map { String(format: "%.1f%%", $0) } ?? "n/a (not on battery)"
        print(String(format: "Sanity check: full battery %.1f Wh (%.0f mAh, %.2f V), now %.1f%%%@",
                     battery.fullEnergyWh, battery.fullCapacityMAh, battery.voltageMV / 1000,
                     battery.percent, battery.isPluggedIn ? ", plugged in" : ""))
        print(String(format: "Sanity check: last 1h, apps used %.2f Wh = %.1f%% of battery; real drop %@",
                     appJoules / 3600, appPercent, drop))
    }

    // MARK: - Frontmost app

    private func setFrontApp(_ pid: pid_t?) {
        closeFrontSegment()
        frontPid = pid
    }

    /// Adds the time since the last change to the current front app.
    private func closeFrontSegment() {
        let now = Date()
        if let pid = frontPid {
            foregroundSeconds[pid, default: 0] += now.timeIntervalSince(frontSince)
        }
        frontSince = now
    }

    /// Returns foreground seconds per PID since the last call, then starts counting again.
    private func takeForegroundTimes() -> [pid_t: TimeInterval] {
        closeFrontSegment()
        let result = foregroundSeconds
        foregroundSeconds = [:]
        return result
    }

    // MARK: - Power source (IOKit)

    private static func currentPowerSource() -> PowerSource {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else {
            return .charging
        }
        return type == kIOPSBatteryPowerValue ? .battery : .charging
    }

    // MARK: - Saving and loading

    private func save() {
        guard hasUnsavedChanges else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(samples).write(to: fileURL, options: .atomic)
            hasUnsavedChanges = false
            lastSaveTime = Date()
        } catch {
            print("Battery Vampire: could not save history: \(error)")
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }  // no file yet on first launch
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            samples = try decoder.decode([HistorySample].self, from: data)
            removeOldSamples()
            print("Battery Vampire: loaded \(samples.count) saved samples from \(fileURL.path)")
        } catch {
            print("Battery Vampire: saved history is unreadable, starting fresh: \(error)")
        }
    }
}
