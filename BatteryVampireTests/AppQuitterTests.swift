import AppKit
import Testing
@testable import BatteryVampire

/// These tests only CHECK which apps may be quit. They never quit anything.
struct AppQuitterTests {
    @Test func neverQuitsBatteryVampireItself() {
        #expect(!AppQuitter.isSafeToQuit(NSRunningApplication.current))
    }

    @Test func neverQuitsSystemApps() {
        for bundleID in ["com.apple.finder", "com.apple.dock", "com.apple.systemuiserver",
                         "com.apple.controlcenter", "com.apple.loginwindow"] {
            #expect(AppQuitter.quittableApp(bundleID: bundleID) == nil, "\(bundleID) must not be quittable")
        }
        #expect(AppQuitter.quittableApp(bundleID: nil) == nil)
    }

    /// Checks every app running right now: anything we would offer to quit must be a normal user app.
    @Test func everyQuittableAppIsARegularUserApp() {
        for app in NSWorkspace.shared.runningApplications where AppQuitter.isSafeToQuit(app) {
            let name = app.localizedName ?? "?"
            #expect(app.activationPolicy == .regular, "\(name)")
            #expect(app.processIdentifier != getpid(), "\(name)")
            #expect(app.processIdentifier > 1, "\(name)")
            #expect(!(app.bundleURL?.path.hasPrefix("/System/Library/CoreServices/") ?? false), "\(name)")
        }
    }

    /// Background-only processes (no Dock icon) are never quittable.
    @Test func backgroundProcessesAreNeverQuittable() {
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .regular {
            #expect(!AppQuitter.isSafeToQuit(app), "\(app.localizedName ?? "?")")
        }
    }

    // MARK: - The same rules with fake apps

    private let myPID: pid_t = 500
    private let myUID: uid_t = 501
    private let myBundleID = "com.alon.BatteryVampire"

    private func fakeApp(_ bundleID: String?, path: String? = "/Applications/Some App.app", pid: pid_t = 1234,
                         regular: Bool = true, terminated: Bool = false, owner: uid_t? = 501) -> AppQuitter.Candidate {
        AppQuitter.Candidate(bundleID: bundleID, bundlePath: path, pid: pid, isRegularApp: regular,
                             isTerminated: terminated, ownerUID: owner)
    }

    private func canQuit(_ app: AppQuitter.Candidate) -> Bool {
        AppQuitter.isSafeToQuit(app, myPID: myPID, myBundleID: myBundleID, myUID: myUID)
    }

    /// Proves the rules are not just "always no".
    @Test func normalUserAppGetsAQuitButton() {
        #expect(canQuit(fakeApp("com.tinyspeck.slackmacgap")))
    }

    @Test func fakeBatteryVampireNeverGetsAQuitButton() {
        #expect(!canQuit(fakeApp(myBundleID)))         // same bundle ID
        #expect(!canQuit(fakeApp("other.id", pid: myPID)))  // same process
    }

    @Test func finderDockAndSystemAppsNeverGetAQuitButton() {
        // Even if they were in /Applications and owned by the user.
        for bundleID in ["com.apple.finder", "com.apple.dock", "com.apple.systemuiserver",
                         "com.apple.controlcenter", "com.apple.loginwindow"] {
            #expect(!canQuit(fakeApp(bundleID)), "\(bundleID)")
        }
        #expect(!canQuit(fakeApp("com.example.core", path: "/System/Library/CoreServices/Some.app")))
        #expect(!canQuit(fakeApp("com.example.root", owner: 0)))     // owned by root
        #expect(!canQuit(fakeApp("com.example.other", owner: 502)))  // another user
        #expect(!canQuit(fakeApp("com.example.unknown", owner: nil)))  // owner unknown
        #expect(!canQuit(fakeApp("com.example.launchd", pid: 1)))
    }

    @Test func backgroundTerminatedAndUnnamedAppsNeverGetAQuitButton() {
        #expect(!canQuit(fakeApp("com.example.helper", regular: false)))
        #expect(!canQuit(fakeApp("com.example.gone", terminated: true)))
        #expect(!canQuit(fakeApp(nil)))
    }
}
