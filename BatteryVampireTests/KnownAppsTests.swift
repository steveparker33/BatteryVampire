import Foundation
import Testing
@testable import BatteryVampire

/// Tests the known-apps list with fake JSON. Never downloads anything.
struct KnownAppsTests {
    private let validJSON = #"""
    [
      { "bundleId": "com.google.Chrome", "name": "Google Chrome", "problem": "Many tabs.", "tip": "Close tabs you don't use." },
      { "bundleId": "electron", "name": "Electron apps", "problem": "Built-in browser.", "tip": "Quit it when you're not using it." }
    ]
    """#

    private func data(_ text: String) -> Data { Data(text.utf8) }

    @Test func validJSONLoads() throws {
        let apps = try #require(KnownApps.parse(data(validJSON)))
        #expect(apps.count == 2)
        #expect(apps[0] == KnownApp(bundleId: "com.google.Chrome", name: "Google Chrome",
                                    problem: "Many tabs.", tip: "Close tabs you don't use."))
    }

    @Test func invalidJSONIsRejectedWithoutCrashing() {
        #expect(KnownApps.parse(data("")) == nil)
        #expect(KnownApps.parse(data("not json at all")) == nil)
        #expect(KnownApps.parse(data(#"[{"bundleId": "com.google.Chrome""#)) == nil)          // cut off
        #expect(KnownApps.parse(data(#"[{"bundleId": "com.google.Chrome", "tip": "x"}]"#)) == nil)  // fields missing
        #expect(KnownApps.parse(data(#"{"bundleId": "a", "name": "a", "problem": "a", "tip": "a"}"#)) == nil)  // not a list
        #expect(KnownApps.parse(data("[]")) == nil)  // empty list must not wipe out the tips
        #expect(KnownApps.parse(Data([0xFF, 0xFE, 0x00, 0x42])) == nil)  // random bytes
    }

    @Test func entriesWithoutBundleIDOrTipAreSkipped() throws {
        let json = #"""
        [
          { "bundleId": "", "name": "A", "problem": "p", "tip": "t" },
          { "bundleId": "b", "name": "B", "problem": "p", "tip": "" },
          { "bundleId": "c", "name": "C", "problem": "p", "tip": "t" }
        ]
        """#
        let apps = try #require(KnownApps.parse(data(json)))
        #expect(apps.map(\.bundleId) == ["c"])
    }

    /// Downloaded copy first, then the bundled copy.
    @Test func fallsBackToTheNextValidCopy() {
        let valid = data(validJSON)
        #expect(KnownApps.firstValidList([data("broken"), valid]).count == 2)  // bad download → bundled
        #expect(KnownApps.firstValidList([nil, valid]).count == 2)             // no download → bundled
        #expect(KnownApps.firstValidList([data("broken"), nil]).isEmpty)       // nothing valid → no tips, no crash
        #expect(KnownApps.firstValidList([]).isEmpty)
    }

    @Test func matchesByBundleID() throws {
        let apps = try #require(KnownApps.parse(data(validJSON)))
        #expect(KnownApps.match(bundleID: "com.google.Chrome", isElectron: false, in: apps)?.name == "Google Chrome")
        #expect(KnownApps.match(bundleID: "COM.GOOGLE.CHROME", isElectron: false, in: apps)?.name == "Google Chrome")
        #expect(KnownApps.match(bundleID: "com.apple.Safari", isElectron: false, in: apps) == nil)
    }

    @Test func electronEntryOnlyForElectronAppsWithoutTheirOwnEntry() throws {
        let apps = try #require(KnownApps.parse(data(validJSON)))
        #expect(KnownApps.match(bundleID: "com.example.chat", isElectron: true, in: apps)?.bundleId == "electron")
        #expect(KnownApps.match(bundleID: "com.example.chat", isElectron: false, in: apps) == nil)
        // Its own entry wins over the general Electron one.
        #expect(KnownApps.match(bundleID: "com.google.Chrome", isElectron: true, in: apps)?.name == "Google Chrome")
    }

    @Test func downloadsAtMostOncePerDay() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(KnownApps.shouldCheck(lastCheck: nil, now: now))                              // never checked
        #expect(!KnownApps.shouldCheck(lastCheck: now.addingTimeInterval(-3600), now: now))   // 1 hour ago
        #expect(!KnownApps.shouldCheck(lastCheck: now.addingTimeInterval(-23 * 3600), now: now))
        #expect(KnownApps.shouldCheck(lastCheck: now.addingTimeInterval(-25 * 3600), now: now))
        #expect(KnownApps.shouldCheck(lastCheck: now.addingTimeInterval(3600), now: now))     // clock went back
    }

    /// The copy inside the app must always be valid, because it's used when there is no download.
    @Test func bundledFileIsValid() throws {
        let url = try #require(Bundle.main.url(forResource: "known-apps", withExtension: "json"))
        let apps = try #require(KnownApps.parse(try Data(contentsOf: url)))
        #expect(apps.count >= 10)
        #expect(Set(apps.map(\.bundleId)).count == apps.count, "bundle IDs must be unique")
        #expect(apps.contains { $0.bundleId == KnownApps.electronKey })
        for app in apps {
            #expect(!app.name.isEmpty && !app.problem.isEmpty && !app.tip.isEmpty, "\(app.bundleId)")
        }
    }
}
