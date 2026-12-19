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
    let apps: [AppRecord]
}

/// Totals for one app over a time range, ready for the UI.
struct AppSummary {
    let name: String
    let bundleID: String?
    let energyJoules: Double
    let cpuSeconds: Double
    let energyShare: Double      // % of all apps' energy in the range
    let backgroundShare: Double  // % of this app's energy used while in the background
}

/// Keeps the last 6 hours of samples in memory and in a small JSON file.
final class UsageHistory {
    static let shared = UsageHistory()

    private(set) var samples: [HistorySample] = []

    private let keepDuration: TimeInterval = 6 * 60 * 60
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
        samples.append(HistorySample(time: Date(), power: Self.currentPowerSource(), apps: apps))
        removeOldSamples()
        hasUnsavedChanges = true

        if Date().timeIntervalSince(lastSaveTime) >= saveInterval {
            save()
        }

        printSummary()
    }

    // MARK: - Functions for the UI

    /// Apps sorted by energy used in the last `hours`, biggest first.
    func topApps(lastHours hours: Double) -> [AppSummary] {
        var total: Double = 0
        var byApp: [String: (name: String, bundleID: String?, weight: Double, energy: Double,
                             cpu: Double, background: Double)] = [:]

        for sample in samples(lastHours: hours) {
            for app in sample.apps {
                let key = app.bundleID ?? app.name
                var entry = byApp[key] ?? (app.name, app.bundleID, 0, 0, 0, 0)
                entry.weight += app.weight
                entry.energy += app.energyJoules ?? 0
                entry.cpu += app.cpuSeconds
                if app.state == .background { entry.background += app.weight }
                byApp[key] = entry
                total += app.weight
            }
        }

        return byApp.values
            .map { entry in
                AppSummary(name: entry.name,
                           bundleID: entry.bundleID,
                           energyJoules: entry.energy,
                           cpuSeconds: entry.cpu,
                           energyShare: total > 0 ? entry.weight / total * 100 : 0,
                           backgroundShare: entry.weight > 0 ? entry.background / entry.weight * 100 : 0)
            }
            .sorted { $0.energyShare > $1.energyShare }
    }

    /// % of all apps' energy that this app used in the last `hours`. `app` is a bundle ID or name.
    func energyShare(_ app: String, lastHours hours: Double) -> Double {
        summary(for: app, lastHours: hours)?.energyShare ?? 0
    }

    /// % of this app's own energy that was used while it was in the background.
    func backgroundShare(_ app: String, lastHours hours: Double) -> Double {
        summary(for: app, lastHours: hours)?.backgroundShare ?? 0
    }

    // MARK: - Helpers

    private func summary(for app: String, lastHours hours: Double) -> AppSummary? {
        topApps(lastHours: hours).first { $0.bundleID == app || $0.name == app }
    }

    private func samples(lastHours hours: Double) -> [HistorySample] {
        let cutoff = Date().addingTimeInterval(-hours * 60 * 60)
        return samples.filter { $0.time >= cutoff }
    }

    private func removeOldSamples() {
        let cutoff = Date().addingTimeInterval(-keepDuration)
        samples.removeAll { $0.time < cutoff }
    }

    /// Test output for the Xcode console.
    private func printSummary() {
        for app in topApps(lastHours: 1).prefix(3) {
            let share = String(format: "%.0f", app.energyShare)
            let background = String(format: "%.0f", app.backgroundShare)
            print("Last 1h: \(app.name) \(share)% of energy (\(background)% in background)")
        }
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
