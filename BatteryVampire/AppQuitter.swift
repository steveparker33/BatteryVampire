import AppKit
import Darwin

/// Quits apps safely: only regular user apps, always a normal quit, never a force quit.
enum AppQuitter {
    /// These have the .regular policy but are part of macOS. Never offer to quit them.
    static let protectedBundleIDs: Set<String> = [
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

    /// The facts about a running app that decide if it may be quit.
    /// Kept separate from NSRunningApplication so tests can use fake apps.
    struct Candidate {
        let bundleID: String?
        let bundlePath: String?
        let pid: pid_t
        let isRegularApp: Bool  // .regular activation policy (has a Dock icon)
        let isTerminated: Bool
        let ownerUID: uid_t?    // nil if we can't read it
    }

    static func isSafeToQuit(_ app: NSRunningApplication) -> Bool {
        isSafeToQuit(Candidate(bundleID: app.bundleIdentifier,
                               bundlePath: app.bundleURL?.path,
                               pid: app.processIdentifier,
                               isRegularApp: app.activationPolicy == .regular,
                               isTerminated: app.isTerminated,
                               ownerUID: ownerUID(of: app.processIdentifier)))
    }

    /// The safety rules. Pure function: `myPID`, `myBundleID` and `myUID` describe Battery Vampire itself.
    static func isSafeToQuit(_ app: Candidate, myPID: pid_t = getpid(),
                             myBundleID: String? = Bundle.main.bundleIdentifier, myUID: uid_t = getuid()) -> Bool {
        guard app.isRegularApp, !app.isTerminated else { return false }
        guard app.pid > 1, app.pid != myPID else { return false }  // never launchd, never Battery Vampire itself
        guard let bundleID = app.bundleID,
              bundleID != myBundleID,
              !protectedBundleIDs.contains(bundleID) else { return false }
        // Apps inside CoreServices are part of macOS (Finder, loginwindow, …).
        if let path = app.bundlePath, path.hasPrefix("/System/Library/CoreServices/") { return false }
        // Only apps owned by the current user, never root/system.
        guard let owner = app.ownerUID, owner != 0 else { return false }
        return owner == myUID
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
