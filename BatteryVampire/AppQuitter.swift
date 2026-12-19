import AppKit
import Darwin

/// Quits apps safely: only regular user apps, always a normal quit, never a force quit.
enum AppQuitter {
    /// These have the .regular policy but are part of macOS. Never offer to quit them.
    private static let protectedBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.loginwindow",
    ]

    /// The running app we may offer to quit, or nil if there is none (or it isn't safe).
    static func quittableApp(bundleID: String?) -> NSRunningApplication? {
        guard let bundleID else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first { isSafeToQuit($0) }
    }

    static func isSafeToQuit(_ app: NSRunningApplication) -> Bool {
        guard app.activationPolicy == .regular, !app.isTerminated else { return false }
        guard app.processIdentifier != getpid() else { return false }  // never Battery Vampire itself
        guard let bundleID = app.bundleIdentifier,
              bundleID != Bundle.main.bundleIdentifier,
              !protectedBundleIDs.contains(bundleID) else { return false }
        // Apps inside CoreServices are part of macOS (Finder, loginwindow, …).
        if let path = app.bundleURL?.path, path.hasPrefix("/System/Library/CoreServices/") { return false }
        // Only apps owned by the current user, never root/system.
        return ownerUID(of: app.processIdentifier) == getuid()
    }

    /// Asks "Quit Slack?", then asks the app to quit normally (it can still show "Save changes?").
    /// If it is still running after 10 seconds, tells the user. Never force quits.
    static func confirmAndQuit(_ app: NSRunningApplication, onQuit: @escaping () -> Void) {
        guard isSafeToQuit(app) else { return }
        let name = app.localizedName ?? "This app"

        NSApp.activate()  // so the alert appears in front (we have no Dock icon)
        let alert = NSAlert()
        alert.messageText = "Quit \(name)?"
        alert.informativeText = "\(name) will close normally, so you can still save your work."
        alert.icon = app.icon
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        print("Battery Vampire: asking \(name) to quit")
        guard app.terminate() else {
            showDidNotQuit(app, name: name)
            return
        }

        Task {
            // Check twice per second, for up to 10 seconds.
            for _ in 0..<20 {
                if app.isTerminated {
                    print("Battery Vampire: \(name) quit")
                    onQuit()
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            print("Battery Vampire: \(name) did not quit within 10 seconds")
            showDidNotQuit(app, name: name)
        }
    }

    private static func showDidNotQuit(_ app: NSRunningApplication, name: String) {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "\(name) didn't quit."
        alert.informativeText = "It may be waiting for you to save."
        alert.icon = app.icon
        alert.addButton(withTitle: "Show \(name)")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            app.activate()  // brings the app forward so the user can see its "Save changes?" dialog
        }
    }

    /// User ID of the process owner, or nil if we can't read it.
    private static func ownerUID(of pid: pid_t) -> uid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info.pbi_uid
    }
}
