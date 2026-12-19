import AppKit
import Foundation

/// One app that is known to drain the battery, with a simple tip (one entry in `known-apps.json`).
struct KnownApp: Codable, Equatable {
    let bundleId: String
    let name: String
    let problem: String
    let tip: String
}

/// The list of apps known to drain the battery.
/// Uses the copy bundled inside the app (works offline), and downloads a newer copy at most once per day.
/// The list is only shown as text. Nothing in it is ever run.
final class KnownApps {
    static let shared = KnownApps()

    /// Where to download the latest list from. nil = never download, use the bundled copy only.
    /// Example: URL(string: "https://raw.githubusercontent.com/USER/REPO/main/BatteryVampire/known-apps.json")
    static let updateURL: URL? = nil

    /// The entry with this bundle ID is used for any Electron app that has no entry of its own.
    static let electronKey = "electron"

    private static let checkInterval: TimeInterval = 24 * 60 * 60
    private static let maxDownloadBytes = 256 * 1024  // the real file is a few KB
    private static let lastCheckKey = "knownAppsLastCheck"

    private(set) var apps: [KnownApp] = []
    private var isDownloading = false
    private var isElectron: [String: Bool] = [:]  // bundle ID → has Electron inside (checked once per app)

    private let cacheURL: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("BatteryVampire/known-apps.json")
    }()

    /// Call once at launch: loads the downloaded copy if it's valid, otherwise the bundled one.
    func start() {
        let cached = try? Data(contentsOf: cacheURL)
        let bundled = Bundle.main.url(forResource: "known-apps", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
        apps = Self.firstValidList([cached, bundled])
        print("Battery Vampire: \(apps.count) known apps loaded")
        updateIfNeeded()
    }

    /// Downloads the latest list if the last try was more than a day ago. Cheap to call often.
    func updateIfNeeded(now: Date = Date()) {
        let lastCheck = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
        guard let url = Self.updateURL, !isDownloading, Self.shouldCheck(lastCheck: lastCheck, now: now) else { return }
        // Saved before downloading, so a failing download is also tried only once per day.
        UserDefaults.standard.set(now, forKey: Self.lastCheckKey)
        isDownloading = true
        Task {
            await download(from: url)
            isDownloading = false
        }
    }

    /// The entry for this app, or nil if it's not a known problem app.
    func entry(for bundleID: String?) -> KnownApp? {
        guard let bundleID else { return nil }
        return Self.match(bundleID: bundleID, isElectron: isElectronApp(bundleID), in: apps)
    }

    // MARK: - Pure functions (tested)

    /// The list inside `data`, or nil if the JSON is invalid or has no usable entries.
    static func parse(_ data: Data) -> [KnownApp]? {
        guard let list = try? JSONDecoder().decode([KnownApp].self, from: data) else { return nil }
        let usable = list.filter { !$0.bundleId.isEmpty && !$0.tip.isEmpty }
        return usable.isEmpty ? nil : usable
    }

    /// The first valid list, in order (for example: downloaded copy, then bundled copy). Empty if none is valid.
    static func firstValidList(_ candidates: [Data?]) -> [KnownApp] {
        for case let data? in candidates {
            if let list = parse(data) { return list }
        }
        return []
    }

    /// Exact bundle ID match first (ignoring upper/lower case), then the general Electron entry.
    static func match(bundleID: String, isElectron: Bool, in apps: [KnownApp]) -> KnownApp? {
        if let exact = apps.first(where: { $0.bundleId.lowercased() == bundleID.lowercased() }) {
            return exact
        }
        return isElectron ? apps.first { $0.bundleId == electronKey } : nil
    }

    static func shouldCheck(lastCheck: Date?, now: Date) -> Bool {
        guard let lastCheck else { return true }
        // lastCheck in the future means the clock was changed: check again.
        return lastCheck > now || now.timeIntervalSince(lastCheck) >= checkInterval
    }

    // MARK: - Helpers

    private func download(from url: URL) async {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count <= Self.maxDownloadBytes,
                  let list = Self.parse(data) else {
                print("Battery Vampire: downloaded known-apps list is invalid, keeping the current one")
                return
            }
            apps = list
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: cacheURL, options: .atomic)
            print("Battery Vampire: downloaded known-apps list (\(list.count) apps)")
        } catch {
            print("Battery Vampire: could not download known-apps list: \(error)")
        }
    }

    /// Electron apps have "Electron Framework.framework" inside their app bundle.
    private func isElectronApp(_ bundleID: String) -> Bool {
        if let known = isElectron[bundleID] { return known }
        var result = false
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let framework = appURL.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
            result = FileManager.default.fileExists(atPath: framework.path)
        }
        isElectron[bundleID] = result
        return result
    }
}
