import AppKit
import Darwin

/// Totals for one process since it started (as reported by the kernel).
private struct ProcessReading {
    let startTime: UInt64          // ri_proc_start_abstime, used to detect a reused PID
    let cpuNanoseconds: UInt64     // user + system CPU time
    let energyNanojoules: UInt64?  // nil when only RUSAGE_INFO_V4 is available
}

/// How much one app (main process + its helpers) used between two samples.
struct AppUsage {
    let name: String
    let bundleID: String?
    let pid: pid_t
    let cpuSeconds: Double
    let cpuPercent: Double     // 100% = one full CPU core, like Activity Monitor
    let energyJoules: Double?
}

/// Measures CPU and energy per user app every 60 seconds.
final class UsageSampler {
    static let shared = UsageSampler()

    /// Result of the most recent sample, sorted with the biggest user first.
    private(set) var latest: [AppUsage] = []

    private var task: Task<Void, Never>?
    private var previousReadings: [pid_t: ProcessReading] = [:]
    private var previousSampleTime: UInt64 = 0  // mach_absolute_time() of the last sample

    // Converts Mach time units to nanoseconds (1:1 on Intel, 125:3 on Apple Silicon).
    private let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    // RUSAGE_INFO_V6 has ri_energy_nj. Older macOS versions only support V4 (no energy).
    private lazy var supportsV6: Bool = {
        var info = rusage_info_v6()
        return Self.rusage(getpid(), RUSAGE_INFO_V6, &info) == 0
    }()

    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                self?.takeSample()
                // The tolerance lets macOS group our wake-up with other work, which saves battery.
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(10))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    // MARK: - Sampling

    private func takeSample() {
        let now = mach_absolute_time()

        // Only regular apps (with a Dock icon). This also skips Battery Vampire itself.
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        var appsByPid: [pid_t: NSRunningApplication] = [:]
        for app in apps { appsByPid[app.processIdentifier] = app }
        let bundlePaths: [(path: String, pid: pid_t)] = apps.compactMap { app in
            guard let url = app.bundleURL else { return nil }
            return (url.path + "/", app.processIdentifier)
        }

        var currentReadings: [pid_t: ProcessReading] = [:]
        var cpuByApp: [pid_t: UInt64] = [:]
        var energyByApp: [pid_t: UInt64] = [:]

        for pid in Self.allPids() {
            // Fails for root/system processes and processes that just quit. That's fine: skip them.
            guard let reading = readUsage(of: pid) else { continue }
            currentReadings[pid] = reading

            // The kernel gives totals since the process started, so we need the difference.
            let cpuDelta: UInt64
            let energyDelta: UInt64
            if let old = previousReadings[pid], old.startTime == reading.startTime {
                let newEnergy = reading.energyNanojoules ?? 0
                let oldEnergy = old.energyNanojoules ?? 0
                guard reading.cpuNanoseconds >= old.cpuNanoseconds, newEnergy >= oldEnergy else { continue }
                cpuDelta = reading.cpuNanoseconds - old.cpuNanoseconds
                energyDelta = newEnergy - oldEnergy
            } else if previousSampleTime != 0, reading.startTime >= previousSampleTime {
                // Started after the last sample: everything it used happened in this interval.
                cpuDelta = reading.cpuNanoseconds
                energyDelta = reading.energyNanojoules ?? 0
            } else {
                continue  // First time we see it: no baseline yet.
            }
            guard cpuDelta > 0 || energyDelta > 0 else { continue }

            guard let owner = owningApp(of: pid, appsByPid: appsByPid, bundlePaths: bundlePaths) else { continue }
            cpuByApp[owner, default: 0] += cpuDelta
            energyByApp[owner, default: 0] += energyDelta
        }

        let isFirstSample = previousSampleTime == 0
        let elapsedNanoseconds = toNanoseconds(now - previousSampleTime)
        previousReadings = currentReadings
        previousSampleTime = now

        if isFirstSample {
            print("Battery Vampire: first sample taken. Results in about 60 seconds…")
            return
        }
        guard elapsedNanoseconds > 0 else { return }

        latest = cpuByApp.keys.compactMap { pid -> AppUsage? in
            guard let app = appsByPid[pid] else { return nil }
            let cpuNanoseconds = Double(cpuByApp[pid] ?? 0)
            let cpu = cpuNanoseconds / Double(elapsedNanoseconds) * 100
            let energy = supportsV6 ? Double(energyByApp[pid] ?? 0) / 1_000_000_000 : nil
            let name = app.localizedName ?? app.bundleIdentifier ?? "pid \(pid)"
            return AppUsage(name: name, bundleID: app.bundleIdentifier, pid: pid,
                            cpuSeconds: cpuNanoseconds / 1_000_000_000, cpuPercent: cpu, energyJoules: energy)
        }
        .sorted { ($0.energyJoules ?? $0.cpuPercent) > ($1.energyJoules ?? $1.cpuPercent) }

        let seconds = Double(elapsedNanoseconds) / 1_000_000_000
        printTopApps(seconds: seconds)
        UsageHistory.shared.record(latest, intervalSeconds: seconds)
    }

    private func printTopApps(seconds: Double) {
        print("— Battery Vampire: top apps in the last \(Int(seconds.rounded())) s —")
        for usage in latest.prefix(10) {
            let cpu = String(format: "%.1f", usage.cpuPercent)
            let energy = usage.energyJoules.map { String(format: "%.1f J", $0) } ?? "n/a"
            print("\(usage.name) — CPU \(cpu)% — energy \(energy)")
        }
    }

    // MARK: - Grouping helpers under their app

    /// Finds the app a process belongs to: first by walking up the parent chain,
    /// then (for helpers started by launchd) by checking if the binary lives inside the app bundle.
    private func owningApp(of pid: pid_t,
                           appsByPid: [pid_t: NSRunningApplication],
                           bundlePaths: [(path: String, pid: pid_t)]) -> pid_t? {
        var current = pid
        for _ in 0..<20 {  // limit, just in case
            if appsByPid[current] != nil { return current }
            guard current > 1, let parent = Self.parentPid(of: current), parent != current else { break }
            current = parent
        }
        if let path = Self.executablePath(of: pid) {
            for bundle in bundlePaths where path.hasPrefix(bundle.path) {
                return bundle.pid
            }
        }
        return nil
    }

    // MARK: - Low-level calls (libproc)

    private func readUsage(of pid: pid_t) -> ProcessReading? {
        if supportsV6 {
            var info = rusage_info_v6()
            guard Self.rusage(pid, RUSAGE_INFO_V6, &info) == 0 else { return nil }
            return ProcessReading(startTime: info.ri_proc_start_abstime,
                                  cpuNanoseconds: toNanoseconds(info.ri_user_time + info.ri_system_time),
                                  energyNanojoules: info.ri_energy_nj)
        } else {
            var info = rusage_info_v4()
            guard Self.rusage(pid, RUSAGE_INFO_V4, &info) == 0 else { return nil }
            return ProcessReading(startTime: info.ri_proc_start_abstime,
                                  cpuNanoseconds: toNanoseconds(info.ri_user_time + info.ri_system_time),
                                  energyNanojoules: nil)
        }
    }

    /// Calls proc_pid_rusage. Returns 0 on success.
    private static func rusage<T>(_ pid: pid_t, _ flavor: Int32, _ info: inout T) -> Int32 {
        withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, flavor, $0)
            }
        }
    }

    private func toNanoseconds(_ machTime: UInt64) -> UInt64 {
        // Use Double to avoid overflow for long-running processes.
        UInt64(Double(machTime) * Double(timebase.numer) / Double(timebase.denom))
    }

    private static func allPids() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)  // room for new processes
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard count > 0 else { return [] }
        return Array(pids.prefix(Int(count)))
    }

    private static func parentPid(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(info.pbi_ppid)
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }
}
