# Battery Vampire — Agent Guide

## What this app is
Battery Vampire is a free macOS menu bar app for MacBooks.
It explains in plain, friendly language WHY the battery is draining.
Example: "Slack used 18% of your energy in the last 3 hours while in the background." + a polite "Quit" button.

Tagline: "Catch the apps sucking your battery."

Everything runs locally on the Mac. No servers, no tracking, no paid AI. Privacy is a selling point.

## About the developer
- New to Mac development. Uses Cursor to write code and Xcode to build and run (⌘R).
- English is not their first language: explain changes in short, simple English.
- Always say which file you changed and why, in 1–3 sentences.

## Tech choices
- Swift + SwiftUI, macOS only, Apple Silicon first (Intel nice to have).
- Menu bar app using `MenuBarExtra` with `.menuBarExtraStyle(.window)`.
- No Dock icon (`Application is agent (UIElement)` = YES).
- App Sandbox is OFF (needed to read other apps' usage and quit them). Hardened Runtime stays ON.
- Distributed outside the App Store (GitHub releases, later Sparkle for updates).
- No third-party dependencies unless really needed. Ask first.

## Project structure
- Main code folder: `BatteryVampire/` (Xcode picks up new .swift files here automatically).
- Keep files small and focused, for example:
  - `BatteryVampireApp.swift` — app entry, menu bar
  - `ContentView.swift` — the popup window UI
  - `UsageSampler.swift` — measures per-app energy/CPU
  - `UsageHistory.swift` — stores a few hours of samples
  - `Explainer.swift` — turns numbers into plain sentences
  - `AppQuitter.swift` — safe quitting
  - `KnownApps.swift` + `known-apps.json` — tips for apps known to drain battery (bundled copy + daily download)
- Unit tests: `BatteryVampireTests/` (Swift Testing). Run with ⌘U in Xcode. Tests use fake data and never quit apps.
- Testing guide (automated + manual checklists): `TESTING.md`. Update it when features change.

## Safety rules (must always follow)
1. NEVER offer to quit system processes (WindowServer, kernel_task, launchd, loginwindow, Finder, Dock, SystemUIServer, ControlCenter, or anything owned by root/system). Only regular user apps that appear in `NSWorkspace.shared.runningApplications` with `.regular` activation policy.
2. Quit apps with a normal quit (`NSRunningApplication.terminate()`), so apps can ask "Save changes?". NEVER force-kill (`forceTerminate`, `kill -9`) without asking the user first.
3. Never quit Battery Vampire's own process by mistake.
4. Measure every 30–60 seconds only. The app itself must use almost no battery. No busy loops, no timers faster than needed.
5. No network calls except (later) downloading the small "known problem apps" JSON from GitHub.

## Coding rules
- Simple, readable code over clever code. Add short comments.
- Make the smallest change that works. Don't rewrite files that don't need it.
- The project must build in Xcode with no errors after every change.
- Don't change project settings (signing, sandbox, Info) without saying so clearly.
- When you're not sure how a macOS API behaves, say so instead of guessing.

## Plan (one step at a time)
1. ✅ Setup: Xcode project, menu bar app, opens in Cursor
2. ✅ Measure per-app energy/CPU every 30–60s; verify against Activity Monitor
3. ✅ Store a few hours of history
4. ✅ UI: menu bar icon, top draining apps, one plain sentence each, Quit button
5. ✅ Safety rules applied in the UI
6. Real-world test on battery for ~1 week (done after step 7)
7. ⏳ "Doctor" part: known-problem-apps JSON (hosted on GitHub) + tips  ← CURRENT STEP
8. Apple Developer Program, sign + notarize
9. Distribution: GitHub releases, simple website, Sparkle updates
10. Launch: Reddit (r/macapps, r/MacOS), Product Hunt, Show HN
11. After launch: fix bugs fast, post updates

Only work on the CURRENT STEP unless asked.
