# Battery Vampire — Testing Guide

This file describes how Battery Vampire is tested: what is automated, what must be
checked by hand, and ideas to improve testing later. Keep it updated when features change.

## Quick start
- **Automated tests:** press **⌘U** in Xcode (about 3 seconds).
  From Terminal (inside the folder with `BatteryVampire.xcodeproj`):
  ```
  xcodebuild test -project BatteryVampire.xcodeproj -scheme BatteryVampire -destination 'platform=macOS'
  ```
- **Manual tests:** run the app with **⌘R**, then follow the checklists below.
- **Console logs:** the Xcode console prints the top apps and a "Sanity check" every minute.

## How testing is set up
- Test target: `BatteryVampireTests` (folder `BatteryVampireTests/`), using **Swift Testing**
  (`import Testing`, `@Test`, `#expect`).
- The tests run inside the app (test host = `BatteryVampire.app`), so they use `@testable import BatteryVampire`.
- Shared scheme with a Test action: `BatteryVampire.xcodeproj/xcshareddata/xcschemes/BatteryVampire.xcscheme`.
- **Main idea:** the code that does the math is kept separate from the code that reads the Mac.
  Tests give the math functions fake data, so they're fast, give the same result every time,
  and never touch the real history file.

| Reads the Mac (hard to test) | Pure logic (tested) |
|---|---|
| `BatteryInfo.read()` (IOKit) | `BatteryInfo.parse(_:)` |
| `UsageHistory.topApps(lastHours:)` | `UsageHistory.summarize(_:fullBatteryJoules:)` |
| `UsageHistory.batteryDrop(lastHours:)` | `UsageHistory.batteryDrop(in:)`, `UsageHistory.drainRate(in:minMinutes:)` |
| `UsageHistory.removeOldSamples()` | `UsageHistory.removingOld(_:now:)` |
| `MenuBarIcon.update()` | `MenuBarIcon.shouldWarn(_:)` |
| `ContentView.refresh()` | `ContentView.appsToShow(_:)`, `dropText(drop:hours:)`, `updatedText(since:now:)` |
| — | `Explainer.sentence(...)`, `Explainer.percentText(_:)` |
| — | `Explainer.tip(...)`, `Explainer.idleTip(...)`, `Explainer.batteryTip(history:)` |
| `AppQuitter.isSafeToQuit(NSRunningApplication)` | `AppQuitter.isSafeToQuit(Candidate, myPID:myBundleID:myUID:)` |
| `KnownApps.start()`, download, Electron check | `KnownApps.parse(_:)`, `firstValidList(_:)`, `match(...)`, `shouldCheck(...)` |

- Fake data helpers are in `TestHelpers.swift`. The pretend battery holds **100 Wh**, so
  **1% of battery = 3600 J**, which makes the numbers easy to check.
- Tests read limits from `Thresholds.swift` (not hard-coded numbers), so tuning a
  threshold should not break them.

## Automated tests (61 tests)

### `BatteryInfoTests.swift` — reading the battery
- Apple Silicon format: `MaxCapacity` is 100 (a percent), real mAh is in `BatteryData.AppleRawMaxCapacity`.
  Checks mAh, battery %, and full energy (mAh / 1000 × V × 3600).
- Intel format: mAh directly in `MaxCapacity` / `CurrentCapacity`; charging + plugged in flags.
- No battery (desktop Mac) and empty data → `nil`, no crash.
- Missing voltage → `nil`.
- Real battery on this Mac: full energy between 20 and 200 Wh, % between 0 and 100 (skipped on desktops).

### `UsageHistoryTests.swift` — history math
- Battery % = app energy ÷ full battery energy × 100.
- Background share and "while charging" share per app.
- Apps are sorted biggest first.
- No battery → 0%, no crash.
- Battery drop: adds up drops between battery samples; **ignores time on the charger**; never negative;
  `nil` without battery samples or with old samples that have no battery %.
- Old `history.json` files (without `batteryPercent`) still load.
- Samples older than 6 hours are deleted; newer ones are kept.

### `ExplainerTests.swift` — sentences
- `percentText`: "less than 1%", "about 1%", "about 4%", rounding.
- "Google Chrome used about 4% of your battery in the last hour."
- "Slack used about 2% in the last 3 hours, mostly in the background."
- "(while charging)" suffix.
- "Zoom is still using energy after you stopped using it." — shown when it should be, and NOT shown
  when the background time is too short or the energy is tiny.

### `PopupAndIconTests.swift` — popup rules and menu bar icon
- Only apps at or above `minBatteryPercentToShow` are listed; at most `maxAppsShown`.
- No app above the minimum → empty list ("No vampires found 🧄").
- Warning icon only when background battery use is above `warningBackgroundBatteryPercent`;
  heavy foreground use alone does not warn.
- "Battery dropped 7% in the last hour" / "less than 1%" text.
- "Updated just now / 1 min ago / 5 min ago / over an hour ago" text.

### `AppQuitterTests.swift` — quit safety (never quits anything)
- Battery Vampire itself is never quittable.
- Finder, Dock, SystemUIServer, Control Center, loginwindow are never quittable.
- Every app running right now that we *would* offer to quit is a regular user app
  (not PID 1, not in `/System/Library/CoreServices`, not us).
- Background-only processes are never quittable.
- **Same rules with fake apps** (`AppQuitter.Candidate`): a normal user app *does* get a Quit button
  (so the rules are not just "always no"); Battery Vampire (same bundle ID or same PID), Finder, Dock,
  SystemUIServer, Control Center, loginwindow, apps in CoreServices, apps owned by root or another
  user, PID 1, background-only, already-quit and unnamed apps never do.

### `KnownAppsTests.swift` — known problem apps list (fake JSON, never downloads)
- Valid JSON loads.
- Invalid JSON returns "no list" without crashing: empty text, not JSON, cut-off JSON, missing fields,
  not a list, an empty list `[]`, random bytes.
- Entries without a bundle ID or tip are skipped.
- Fallback order: downloaded copy → bundled copy → no tips (never a crash).
- Matching by bundle ID (upper/lower case doesn't matter); unknown apps get nothing.
- The general `electron` entry is used only for Electron apps that have no entry of their own.
- Download check: at most once per day (also checks again if the clock went backwards).
- The real `known-apps.json` inside the app is valid, has 10+ apps, unique bundle IDs and an `electron` entry.

### `TipsTests.swift` — smart tips
- "You haven't used Slack for 2 hours, but it's still using energy." / "…for an hour…".
- No idle tip when: used less than an hour ago, energy is tiny, the app was quit, no battery, no history.
- Never in front during the saved history → counts from the first sample.
- Max one tip: the known-app tip comes first, then the smart tip, otherwise no tip.
- "Your battery is dropping faster than usual right now.": shown at 30%/hour after 6%/hour; NOT shown
  at a steady speed, while charging, with less than ~1 hour of history, or when the drop is tiny.
- Drain speed (% per hour) skips long gaps between samples (sleep).

### Was it proven that the tests can fail?
Yes. Once, the word "about" was changed to "around" on purpose: 5 tests failed, as expected.
In step 7, root-owned apps were made quittable and an empty `[]` list was accepted on purpose:
exactly the 2 matching tests failed. Do this kind of check again when adding important tests.

## Manual tests (not automated)

Run these before each release, and after changing the UI, the sampler or the quitter.

### 1. Measuring (sampler) — compare with Activity Monitor
- [ ] Run with ⌘R. After ~60 s the console shows "top apps in the last 60 s".
- [ ] Open Activity Monitor → Energy / CPU tab. The top apps should roughly match the console.
- [ ] Helper processes (e.g. "Google Chrome Helper") are counted under their app, not separately.
- [ ] Battery Vampire itself uses almost no CPU in Activity Monitor (should be close to 0%).

### 2. Real battery numbers (sanity check)
- [ ] Unplug the charger. Watch the "Sanity check" console lines for 10+ minutes.
- [ ] "full battery … Wh" looks right for this MacBook (this Mac: ~78 Wh).
- [ ] "real drop" shows a number after 2+ minutes on battery.
- [ ] App energy % is **lower** than the real drop (the screen and macOS also use power). If app energy
      is much HIGHER than the real drop, something is wrong.

### 3. History (survives restart)
- [ ] Run a few minutes, quit with "Quit Battery Vampire", start again.
- [ ] Console says "loaded N saved samples".
- [ ] File exists: `~/Library/Application Support/BatteryVampire/history.json`.

### 4. Popup UI
- [ ] Fresh start (or delete `history.json`): popup says "Collecting data… check back in a few minutes."
- [ ] After 3+ minutes with light use: "No vampires found. Your battery is safe 🧄".
- [ ] Play a heavy video in Chrome for 15–30 min → Chrome appears with icon, name, sentence, Quit button.
- [ ] The Last 1h / Last 3h switch changes the numbers and sentences.
- [ ] On battery: "Battery dropped X% in the last hour" line appears under the title.
      Plug in the charger and reopen: the line is gone.
- [ ] "Updated X min ago" at the bottom looks correct.
- [ ] Close and reopen the popup after a few minutes: data is refreshed (not old).
- [ ] Looks fine in **Light and Dark mode**, and long app names don't break the layout.
- [ ] "Quit Battery Vampire" quits the app.

### 5. Menu bar icon
- [ ] Normal: battery icon.
- [ ] Leave a heavy app working in the background (e.g. video in Chrome behind another app) until it
      uses more than 3% of the battery in an hour → icon turns into a ⚠️ triangle (checked once a minute).
- [ ] Quit that app and wait: the icon goes back to normal once its usage drops out of the last hour.

### 6. Quitting apps (safety — very important)
- [ ] Open TextEdit, type text, don't save. When it is listed, click **Quit**.
- [ ] Alert "Quit TextEdit?" appears. **Cancel** → nothing happens.
- [ ] Click Quit again → **Quit** → TextEdit asks "Save changes?" (normal quit, not force quit).
- [ ] Don't answer. After 10 s: "TextEdit didn't quit. It may be waiting for you to save."
- [ ] "Show TextEdit" brings TextEdit to the front with its save dialog.
- [ ] Quit an app with nothing to save (e.g. Calculator) → it quits and disappears from the list
      (or loses its Quit button).
- [ ] No Quit button for Finder or any system app, even if they appear in the list.
- [ ] Battery Vampire never quits itself through the Quit button.

### 7. Special cases
- [ ] Desktop Mac (no battery): popup says "This Mac has no battery…", no crash.
- [ ] Mac goes to sleep and wakes up: app keeps working, no huge fake numbers after wake.
- [ ] Charging the whole time: sentences say "(while charging)", no "Battery dropped" line.
- [ ] Older macOS without energy data (if we ever support it): app falls back to CPU time, no crash.

### 8. Battery cost of Battery Vampire itself
- [ ] Activity Monitor → Energy tab: Battery Vampire's "Energy Impact" stays very low.
- [ ] No timer faster than 60 s (see the safety rules in `AGENTS.md`).

### 9. Real-world test (Plan step 6)
- [ ] Use the app on battery for about a week of normal work.
- [ ] Write down: wrong or confusing sentences, apps that should (or shouldn't) be listed,
      false warning icons, wrong or annoying tips, crashes. Then tune `Thresholds.swift`.

### 10. Tips and the known-apps list (Plan step 7)
**Automated first:** press **⌘U**. All 61 tests must pass. For step 7 this runs `KnownAppsTests`
(JSON loading, fallback, matching, once-per-day check), `TipsTests` (idle tip, battery tip, one tip per
app), the fake-app safety tests in `AppQuitterTests` and the 6-hour cleanup test in `UsageHistoryTests`.
All of them use fake data: no download, no real history file, no apps quit.

Tips are small grey text with a light bulb icon under the app's sentence. Max one tip per app.
- [ ] Console at launch says "12 known apps loaded" (the bundled list).
- [ ] Known app: play a heavy video in Chrome until it's listed → tip "Close tabs you don't use…".
- [ ] Electron app without its own entry (e.g. Cursor or VS Code) is listed → tip "Quit it when you're
      not using it…". Safari, Notes or other non-Electron apps not in the list → no known-app tip.
- [ ] Idle tip: leave an app that is NOT in the list working in the background for over an hour
      (e.g. a video in Safari behind other windows) → "You haven't used Safari for an hour, but it's
      still using energy." Bring it to the front and reopen the popup → the tip is gone.
- [ ] Battery tip: on battery, work lightly for an hour, then do something heavy for 20 minutes
      (e.g. 4K video + Xcode build) → "Your battery is dropping faster than usual right now." under
      the "Battery dropped" line. Plug in the charger → it's gone.
- [ ] Long tips wrap nicely and look fine in Light and Dark mode.

**JSON fallback** (the cached copy is `~/Library/Application Support/BatteryVampire/known-apps.json`):
- [ ] Broken cache: create that file with the text `broken`, restart the app → console still says
      "12 known apps loaded" and tips still show (bundled copy used). No crash.
- [ ] Valid cache wins: copy `known-apps.json` there and change Chrome's tip text, restart → the popup
      shows your changed text. Delete the file afterwards.
- [ ] Download is OFF while `KnownApps.updateURL` is `nil`: no "downloaded"/"could not download" lines.

**Download** (only after setting `KnownApps.updateURL` in `KnownApps.swift`):
- [ ] Run `defaults delete com.alon.BatteryVampire knownAppsLastCheck`, start the app → console says
      "downloaded known-apps list (N apps)" and the cache file appears.
- [ ] Close and reopen the popup several times → no new download the same day.
- [ ] Set the URL to a file that doesn't exist (or turn off Wi-Fi), delete `knownAppsLastCheck`, start →
      "could not download" or "invalid", tips still show, no crash.
- [ ] Put invalid JSON at the URL → "downloaded known-apps list is invalid, keeping the current one".

## Known gaps / ideas to improve testing
- **UI tests (XCUITest)** for the popup: hard with menu bar apps (the menu bar item is hard to click
  in automated tests). Option: a debug-only setting that opens the popup content in a normal window.
- **Fake data mode:** a debug launch argument (e.g. `-fakeHistory`) that loads made-up history,
  so the popup, empty state and warning icon can be checked by eye in seconds.
- **AppQuitter flow tests:** the confirm alert and the 10 s timeout use `NSAlert` and real apps.
  Could be tested by hiding the alert and the app behind small protocols (fake app that never quits).
- **Sampler tests:** `UsageSampler` reads the kernel (`proc_pid_rusage`). Could split out the
  difference math (new total − old total, reused PIDs, helper grouping) into pure functions and test them.
- **Frontmost tracking tests:** foreground/background time in `UsageHistory` uses NSWorkspace
  notifications. Could inject a clock and fake "app activated" events.
- **Save/load tests:** test `history.json` and `known-apps.json` saving and loading using a temporary
  file path instead of the real Application Support file. (The 6-hour cleanup rule itself is tested.)
- **Download tests:** `KnownApps` downloads with `URLSession`. Could hide it behind a small protocol and
  test "server error", "too big" and "invalid JSON" with a fake downloader.
- **Performance check:** measure that one sample takes only a few milliseconds even with many processes.
- **CI:** run `xcodebuild test` automatically on GitHub Actions for every push (needs a macOS runner).
