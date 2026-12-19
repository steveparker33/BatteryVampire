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
}
