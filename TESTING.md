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
| `BatteryInfo.read()` (IOKit) | `BatteryInfo.parse(_:)`, `batteryWatts(voltageMV:amperageMA:)`, `systemLoadWatts(milliwatts:)` |
| `UsageHistory.topApps(lastHours:)` | `UsageHistory.summarize(_:fullBatteryJoules:)` |
| `UsageHistory.batteryDrop(lastHours:)` | `UsageHistory.batteryDrop(in:)`, `UsageHistory.drainRate(in:minMinutes:)` |
| `UsageHistory.removeOldSamples()` | `UsageHistory.removingOld(_:now:)` |
| `MenuBarIcon.update()` | `MenuBarIcon.shouldWarn(_:)` |
| `ContentView.refresh()` | `ContentView.appsToShow(_:)`, `dropText(drop:hours:)`, `updatedText(since:now:)` |
| `BatteryHealth.read()` (IOKit) | `BatteryHealth.parse(_:)`, `healthPercent(maxMAh:designMAh:)`, `celsius(centiCelsius:)` |
| `HealthCard` (the view) | `HealthLevel.from(healthPercent:)`, `HealthCard.percentText(_:)`, `temperatureText(_:)`, `facts(_:)` |
| `PowerCard` (the view, Swift Charts) | `PowerLevel.from(watts:fullBatteryWh:)`, `PowerCard.wattsText(_:)`, `sentence(...)`, `timeLeftText(hours:)`, `sparklinePoints(...)` |
| — | `Explainer.sentence(...)`, `Explainer.percentText(_:)` |
| — | `Explainer.tip(...)`, `Explainer.idleTip(...)`, `Explainer.batteryTip(history:)` |
| `AppQuitter.isSafeToQuit(NSRunningApplication)` | `AppQuitter.isSafeToQuit(Candidate, myPID:myBundleID:myUID:)` |
| `KnownApps.start()`, download, Electron check | `KnownApps.parse(_:)`, `firstValidList(_:)`, `match(...)`, `shouldCheck(...)` |

- Fake data helpers are in `TestHelpers.swift`. The pretend battery holds **100 Wh**, so
  **1% of battery = 3600 J**, which makes the numbers easy to check.
- Tests read limits from `Thresholds.swift` (not hard-coded numbers), so tuning a
  threshold should not break them.

## Automated tests (90 tests)

### `BatteryInfoTests.swift` — reading the battery
- Apple Silicon format: `MaxCapacity` is 100 (a percent), real mAh is in `BatteryData.AppleRawMaxCapacity`.
  Checks mAh, battery %, and full energy (mAh / 1000 × V × 3600).
- Intel format: mAh directly in `MaxCapacity` / `CurrentCapacity`; charging + plugged in flags.
- No battery (desktop Mac) and empty data → `nil`, no crash.
- Missing voltage → `nil`.
- Real battery on this Mac: full energy between 20 and 200 Wh, % between 0 and 100, watts (if known)
  between 0 and 500 (skipped on desktops).
- **Live watts:** mV × mA ÷ 1,000,000 = W (12000 mV × −1000 mA → 12 W). Only a draining battery
  (negative amperage) gives watts; charging, 0 mA or impossible values (500 W+) → `nil`.
- The amperage that ioreg shows as `18446744073709550670` is read as −946 mA, not a giant number.
- `InstantAmperage` is used before `Amperage`.
- Plugged in: watts come only from `PowerTelemetryData` → `SystemLoad` (mW ÷ 1000), never from the
  battery current. Missing telemetry or `SystemLoad` = 0 → `nil` (show nothing).

### `BatteryHealthTests.swift` — battery health row
- Health % = real max capacity (mAh) ÷ design capacity (mAh) × 100: 4000 / 5000 → 80%,
  6083 / 6249 → 97.3%. Never more than 100% (a new battery can hold a bit more than designed).
- Apple Silicon: `MaxCapacity` = 100 is a percent and is NOT used; `BatteryData.AppleRawMaxCapacity` is.
  Intel: `MaxCapacity` in mAh is used.
- No battery, or missing design / max capacity → `nil` (the whole section is hidden).
- Temperature: hundredths of a degree → °C (3050 → 30.5 °C, shown as "31 °C"); impossible values → `nil`.
- Labels at the limits in `Thresholds.swift` (`goodMinHealthPercent`, `fairMinHealthPercent`):
  Good / Fair / Replace soon. The label uses the rounded % the user sees (79.6% shows "80%" → Good).
- Sentences, condition text (`BatteryHealthCondition`, or "Service recommended" on a permanent failure flag).
- Details grid leaves out facts the Mac doesn't report (no "0 °C").
- Real battery on this Mac: health between 20% and 100% (skipped on desktops).

### `UsageHistoryTests.swift` — history math
- Battery % = app energy ÷ full battery energy × 100.
- Background share and "while charging" share per app.
- Apps are sorted biggest first.
- No battery → 0%, no crash.
- Battery drop: adds up drops between battery samples; **ignores time on the charger**; never negative;
  `nil` without battery samples or with old samples that have no battery %.
- Old `history.json` files (without `batteryPercent` or `watts`) still load.
- `watts` is saved in each sample and survives save + load.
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

### `PowerCardTests.swift` — the power card at the top of the popup
- Label: Calm / Busy / Draining fast just below and above the limits in `Thresholds.swift`
  (`calmMaxBatteryPercentPerHour`, `drainingFastMinBatteryPercentPerHour`).
- Limits are **scaled to the battery size**: the same watts are "Calm" on a 100 Wh battery,
  "Busy" on 50 Wh and "Draining fast" on 20 Wh. Battery size 0 → no crash.
- Big number: whole watts, rounded (8.4 → 8, 8.5 → 9), "<1" below 0.5 W.
- Time left = energy left (Wh) ÷ watts: 72 Wh at 8 W → "About 9 hours left at this rate";
  "About 30 minutes…", "About 1 hour…" (never "60 minutes"), "Less than 5 minutes…",
  "More than a day…". A negative energy left never gives a negative time.
- Charging → "Charging"; plugged in but not charging (full, or paused at 80%) → "Plugged in".
- Sparkline: only the last hour, samples without watts are skipped (not drawn as 0),
  and the line ends with the reading taken right now.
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
exactly the 2 matching tests failed. For live watts, the battery math was changed on purpose to
ignore the sign and divide by 1000 instead of 1,000,000: 3 watts tests failed.
For battery health, the temperature was divided by 10 instead of 100 on purpose: the 2 temperature
tests failed.
Do this kind of check again when adding important tests.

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

### 2b. Live total power (the power card at the top of the popup)
The number is read every 60 s (with each sample) and when the popup opens. It is not live between
those moments, so compare right after opening the popup.
- [ ] **On battery:** open the popup and, at the same time, run in Terminal:
      `sudo powermetrics --samplers battery,cpu_power -i 5000 -n 3`
      If it prints a battery discharge/power value, the popup should be within about ±2 W
      (the Mac's use changes from second to second, so take a calm moment).
      Note: "Combined Power (CPU + GPU + ANE)" is only the chip. It must be **lower** than the
      popup number, because the screen, SSD, Wi-Fi etc. are not included.
- [ ] Also compare with the **Raycast "Battery Drain"** extension (or `ioreg -rw0 -c AppleSmartBattery |
      grep -E '"(Voltage|InstantAmperage)"'`: volts × amps). Numbers should be close.
- [ ] Start something heavy (video export, Xcode build), reopen the popup → the watts go clearly up.
- [ ] **Plugged in (Apple Silicon):** reopen the popup. The line should show a realistic number (not
      the charging power of the battery). Compare with Raycast "Battery Drain" / `powermetrics`.
      If there is no `PowerTelemetryData` → `SystemLoad`, the line must be **hidden** (not 0 W).
- [ ] Charge from a low % (battery charging fast): the number should NOT jump to the 30–90 W the
      charger delivers; it should stay close to the on-battery number for the same work.
- [ ] `history.json` contains `"watts"` in new samples.

**Card look and text:**
- [ ] Fresh start: the card shows the big number and label, but no sparkline yet (needs 1 saved
      sample + now). After a few minutes the sparkline appears on the right.
- [ ] After an hour of mixed work: the sparkline is a smooth line in the label's color, no axes or labels,
      and it goes up when you did something heavy.
- [ ] Light work → green "Calm"; Xcode build or video export → yellow "Busy" or red "Draining fast"
      (reopen the popup to see the new value).
- [ ] On battery: "About N hours left at this rate". Roughly compare with the time in the macOS
      battery menu (ours is "at this rate", so it moves more).
- [ ] Charging → "Charging". Plugged in at 100% (or paused at 80%) → "Plugged in".
- [ ] Light **and** Dark mode: rounded card with a soft background and thin border; the yellow "Busy"
      label text is readable in Light mode.
- [ ] A 3-digit number (100+ W) stays on one line next to "Draining fast".
- [ ] Intel MacBook plugged in (no telemetry): no card at all, no "0 W".

### 2c. Battery health (row near the bottom of the popup)
Health is read only when the popup opens (it changes very slowly).
- [ ] Open **System Settings → Battery → Battery Health (ⓘ)**. Compare "Maximum Capacity" with our %.
      Note: macOS may round or use a slightly different capacity value, so ours can be a few % lower
      (this Mac: macOS says 100%, ours says 97% = 6083 / 6249 mAh). A difference of 5% or more is a bug.
- [ ] Cycle count matches `system_profiler SPPowerDataType | grep -i cycle`.
- [ ] If the Mac reports temperature/condition, they look sensible (temperature roughly 20–45 °C).
      Rows the Mac doesn't report are simply not shown. This M4 Max shows only "Cycles".
- [ ] Label color: green "Good" (80%+), yellow "Fair" (60–79%), red "Replace soon" (below 60%).
- [ ] Click the row → it opens smoothly (ring gauge, grid, one sentence) and the chevron turns.
      Click again → it closes. The popup window grows/shrinks without jumping around.
- [ ] Same card look as the power card, in **Light and Dark mode**.
- [ ] Desktop Mac (no battery): no health row at all.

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
- [ ] For the 1-week real-world test, set the DEBUG value to 1.0 too, so results are realistic.
      (`minBatteryPercentToShow` in `Thresholds.swift` is 0.1 in DEBUG builds and 1.0 in release builds.)
- [ ] Use the app on battery for about a week of normal work.
- [ ] Write down: wrong or confusing sentences, apps that should (or shouldn't) be listed,
      false warning icons, wrong or annoying tips, crashes. Then tune `Thresholds.swift`.

### 10. Tips and the known-apps list (Plan step 7)
**Automated first:** press **⌘U**. All tests must pass. For step 7 this runs `KnownAppsTests`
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
