# Testing

## Running the suite

```bash
swift test                            # core and app-model tests
swift test --filter ViperCoreTests    # core library logic only
swift test --filter ViperAppTests     # AppModel-level behavior tests
bash scripts/test-ui.sh               # native macOS UI tests (requires full Xcode)
```

No test may install, remove, or upgrade anything, touch the real `~/Library/Application Support/Viper`, read `UserDefaults.standard`, or invoke real package managers or the network.

## What's covered

`ViperCoreTests` exercises the pure logic: journals and write-ahead recovery, the update checker (streaming, retries, cancellation), update review/dependency math, the operation coordinator's blocking table, storage growth comparison, scanners, uninstall planning, and System profile/CPU/health/report interpretation.

`ViperAppTests` drives the real `AppModel` through `AppEnvironment` — a swap table (`AppEnvironment.current`) for everything the model reaches outside the process:

- `supportDirectory`/`cachesDirectory` point at per-test temp dirs (created in `setUp`, removed in `tearDown`, including restoring any chmod used to simulate permission failures)
- `defaults` is a `UserDefaults(suiteName: "viper-tests-<uuid>")` suite, removed in `tearDown`
- `systemIntegration = false` skips `applyAppearance`/NSApplication, the Full Disk Access probe, app-usage observation, and capacity reads
- `readApplications`, `commandLineTools`, `checkUpdates`, `notCovered`, `upgrade`, `verifyRecovery`, `readSystem`, and `copySystemReport` are fakes for the flows under test; unexpected requests fail the test
- Uninstall fixtures also inject `homeDirectory`, `homebrewPrefixes`, `runningApplications`, `trash`, `trashApplication`, and `uninstallPackage`. Their Trash is a directory inside the fixture; no real app, Trash operation, or package manager is used.

Covered flows: update-all happy path (incl. write-ahead journal assertions *inside* the fake upgrade), read-only mode, unwritable journal directory, journal failure mid-queue, offline/partial update checks and retry-of-failed, cancelled checks, interrupted-operation verification and dismissal across a fresh `AppModel`, quit-while-updating, and update-vs-check mutual exclusion.

`AppModelUninstallTests` adds 15 isolated flows: app and selected data removal/Put back, visible read-only and journal blockers, missing or failed inventory with related data kept, canonical home aliases, required-target revalidation, cancelled and unverified Trash operations, retry with reset selection, package-manager injection and post-removal inventory refresh, legacy ignored-app settings migration, cancellation/late planning results, quit settlement, single-target journal-write failure, and rebuildable-only default selection. Preferences and app data are never preselected; the shared selection policy still supports exact junk caches, developer caches, and old temporary files.

`AppModelSystemTests` adds five isolated flows: no launch-time collection and deduplicated reads, failed refresh retaining its snapshot, cancellation retaining its snapshot and clearing busy state, quitting during a read, and copying only the injected fixture report. `SystemSnapshotTests` adds eleven core cases covering Apple silicon/Intel data, internal battery versus UPS, charge versus wear, invalid and unknown values, CPU deltas/resets, conservative concern rules, shared APFS space, multiple displays/unsupported brightness, report redaction, and binary RAM versus decimal storage units. The coordinator tests also verify System's concurrency and reset blockers.

`QuickToolTests` verifies the palette registry stays finite and unique, multi-term/case/diacritic-insensitive matching, whitespace and no-result queries, favorites-first ordering, pin sanitization, settings migration that preserves read-only mode and theme, and home-prefix abbreviation for the folder row. `AppModelQuickToolsTests` verifies Open actions navigate and dismiss the palette without touching providers or stored state, refused actions leave it open with the page unchanged, pins persist across a fresh model, blocked/disabled/excluded actions start nothing, and the folder, cleanup, system, combined Mac scan and update-check tools each take exactly their existing provider route — including in read-only mode. Concurrency helpers are actor-backed; gates are released in tearDown before the environment is restored.

When adding a model-level test: swap `AppEnvironment.current` in `setUp`, restore `.live` in `tearDown`, and prefer small `until { ... }` polling helpers over sleeps.

`PointerTrackerTests` observes the glass sheen's publisher directly. Repeated stationary positions and repeated exits must not request more redraws; movement and leaving/re-entering must still publish. These tests create no `AppModel` and use no system integration.

`OverviewContentTests` checks scan composition, unclassified space, inconsistent/overflowing saved counts, and chronological activity with failure outcomes intact. These presentation tests require no system integration or filesystem access.

`AppInventoryOrderTests` checks that unknown use sorts after known dates, unmeasured size is not treated as zero, and unknown vendors sort last. `SparkleDiscoveryTests` checks that feed addresses must be plain HTTPS, a newer compatible version is offered without becoming an install, an incompatible or non-numeric version is not offered, and an empty feed is a failed source. `ActivityTimelineTests` checks that updates and quits cannot be rolled back, put-back needs a recorded Trash path, a later put-back hides that offer, interrupted package and removal work stays visible, exported paths can be redacted, and a Trash copy is moved back only while the original path is empty. `StartupInventoryTests` checks owner, loaded and disabled status, protected machine-wide items, an unknown owner, an unread launchd list, a broken plist, the item limit, and the Login Items settings link. `DuplicateFinderTests` checks exact byte groups, rejected same-size differences, hard links, symbolic links, empty files, excluded folders, kept copies, the retained original, the memory bound, cancellation, and a byte-count mismatch. `StorageFileListTests` checks that a missing last-opened date is not filled in from the modification date, unknown dates stay out of an age filter, kept paths are omitted, and age produces no selection. `MacScanReviewTests` checks that overlapping cleanup and storage paths are counted once, uncertain leftovers stay out of the total, and cancelled or failed checks cannot contribute stale findings. `AppModelMacScanTests` runs the five checks through fakes: a full review starts no cleanup or update, one failed check can be retried alone, cancelling system health leaves the others, a second pass does not start while the first is running, and a blocked storage scan stays visible.

## Native UI tests

`scripts/test-ui.sh` generates `.build/ui-tests/ViperUITests.xcodeproj` from the current source folders, then runs its shared `ViperUITests` scheme. The generator uses Python's standard library; no project-generation dependency is needed. The generated project and build products are ignored by Git. Regenerate before opening it in Xcode if source files changed:

```bash
python3 scripts/generate-ui-test-project.py
open .build/ui-tests/ViperUITests.xcodeproj
```

Run in an unlocked macOS desktop session with Xcode's UI automation permission. Tests interact with a visible test app; avoid using its windows during a run. Arguments pass through to `xcodebuild`, for example:

```bash
bash scripts/test-ui.sh -only-testing:ViperUITests/UpdatesUITests/testUpdateAllReviewsThenRunsOnlyEligiblePackages
bash scripts/test-ui.sh -resultBundlePath .build/ui-tests/Results.xcresult
```

Use a new result-bundle path for each run. CI's default SwiftPM job remains suitable for runners without a UI session.

The host has its own bundle identifier, `app.viper.cleaner.uitest-host`. Only the generated UI-test project defines `VIPER_UI_TESTING`; its app target compiles `Tests/ViperUITests/Support/UITestEnvironment.swift`. Its `AppEnvironment` uses a per-test temporary directory, a unique defaults suite, and fake inventory, update, recovery, and system providers. The host brings its own window forward, and compact scenarios resize only that window. Copy report writes a fixture file instead of changing the clipboard. Missing fixture configuration fails immediately; it never falls back to live state. The normal SwiftPM and distribution builds do not contain the fixture code. Tests launch and terminate only the test host, then remove their fixtures and defaults. They do not change the Mac's keyboard-navigation or VoiceOver preferences.

`Tests/ViperUITests/Cases/UpdatesUITests.swift` covers:

- Update all requires review and runs only eligible Homebrew/npm fixtures; App Store notices stay out of the queue.
- Read-only mode requires enabling changes and then a separate update review; cancelling starts nothing.
- Selection and review keyboard shortcuts: Escape, Return, and Cmd-,.
- Offline source retry preserves successful results and repeats only the failed source.
- Cancelling a check keeps partial results and starts no updates.
- An unwritable recovery journal shows an error and prevents every update.
- An interrupted run is verified without replaying it, and dismissal persists across app relaunch.

`Tests/ViperUITests/Cases/OverviewUITests.swift` covers:

- Populated storage/category/folder data, separate unverified App Store notices, one primary scan action, and Review updates navigation that starts no new checks or upgrades.
- Unknown capacity and unchecked apps in an empty state, followed by one combined Mac scan restricted to temporary fixtures. Successful checks have no redundant Retry action.
- Saved check results that never offer current update availability, using the Website theme at the minimum 960-point window width.
- Partial-scan and low-storage warnings, the Growing switch, and the incomplete-comparison label.

Overview screenshots capture only the test host's main window and use sample data. Space and Website themes, empty state, growth/activity, and compact layouts are attached to the result bundle.

`Tests/ViperUITests/Cases/SystemUITests.swift` covers:

- Collection starts only after opening System; laptop charge/capacity stay distinct, refresh runs once, and Copy report writes only fixture data.
- The 960-point Website layout identifies a desktop without a battery and labels unavailable health data explicitly.
- Measured thermal, pressure, battery-service, and space concerns appear without changing anything.
- A failed refresh leaves the previous reading visible and available to copy.
- Cancelling and leaving the page unwind collection; re-entering permits another read.

System screenshots cover the summary, hardware/displays, startup storage/macOS, compact desktop, warnings, and failed refresh. Detail screenshots wait until the target metrics are inside the window, so existence of offscreen accessibility elements cannot pass as a visual check.

`Tests/ViperUITests/Cases/UninstallerUITests.swift` covers five flows:

- One app-row action, no Ignore/Components controls, explicit related-data selection, confirmed fixture removal, and Put everything back.
- Enabling reviewed changes inside the review sheet starts no removal; uninstall needs a separate confirmation.
- Failed tool inventory still permits app-only removal and keeps related data.
- An unwritable recovery journal displays its error inside the sheet and keeps the app.
- Cancelling Trash keeps the app/data and offers a fresh review.

Uninstaller screenshots show the simplified row, the selected app/settings review, and the journal-error state. Every app/data path is a temporary fixture. For identifiers containing long file paths, use `matching(NSPredicate(format: "identifier == %@", identifier))`: XCTest's shorthand identifier lookup truncates at 128 characters.

`Tests/ViperUITests/Cases/QuickToolsUITests.swift` covers the ⌘K palette against `quick-tools*` fixture scenarios (fake storage/junk/leftovers/startup reads and a slow update check; every mutation handler fails closed):

- ⌘K search and Return navigate without any provider calls — the first case types without clicking, so search auto-focus is covered; Escape opens/closes harmlessly.
- Arrow selection distinguishes "Open Updates" from "Check for updates"; the explicit check invokes only the fake check and still requires the update review before any upgrade.
- Tab/Shift-Tab walks search → run → pin → Close across single and multiple matches; Space presses only the focused control; spaces typed in search stay spaces; ⌘⇧P toggles the selected pin without executing.
- Focus follows selection across rows: Tab to a row's run, Down carries it to the next tool's run, Space runs exactly that check — and pinning a different row reorders favorites without losing the selection.
- A pinned tool survives relaunch in the sidebar Favorites menu and dispatches through the same gating; unpinning the last favorite removes the menu.
- Empty results ignore Return/arrows; a running check makes its row disabled with a visible reason and cannot be duplicated; the page's cancel still works.
- ⌘K during an update review never covers or dismisses the sheet and no upgrade starts.

Quick-tools screenshots capture the palette in both themes, the minimum-size window, the focused pin, and disabled/empty states — the test host's window only. The Favorites capture shows the menu affordance; the OS popup is a separate window, so menu contents are verified by native item queries instead.

Use stable accessibility identifiers for app controls and scope native dialog queries to `app.sheets`, since macOS can expose a duplicate button in the Touch Bar. Match native text against its accessibility `value` as well as `label`; use an unrestricted descendant query for SwiftUI headers, which can have a different native query role. The tests check observable UI state and the fake provider's call trace; they never invoke a package manager.

## Uninstaller and overlap validation — 10 October 2026

- `swift test`: **284 tests; 281 passed, 3 opt-in benchmarks skipped**, zero failures (239 core / 45 app-model).
- The final native UI suite passed **24 tests**, including five Uninstaller flows and simplified Overview/Mac scan navigation. Result bundle: `.build/ui-tests/UninstallerFinalRun.xcresult`.
- `swift build -c release` and `bash scripts/build-app.sh release --skip-build` passed. Signature verification, the bundle property-list check, and `git diff --check` passed.
- The first UI pass exposed outdated test targets and XCTest's 128-character shorthand identifier limit; corrected queries and assertions passed in both the targeted rerun and full final run. The Swift suite verified canonical fixture paths and retained junk/developer/temporary defaults alongside the new personal-data selection policy.
- Read-only production screens were captured; real user-app removal, administrator authorization, and package-manager mutations were not exercised. Automated removals/restores use temporary fixtures and fake providers.
- See the [fix report and inspected screenshots](audits/2026-10-10/FIXES.md).

## Audit-fix validation — 9 October 2026

- `swift test`: 225 tests; **222 passed, 3 opt-in benchmarks skipped**, zero failures.
- The full native UI suite passed **19 tests**, including new cleanup/permission-reset coverage and saved-update continuity. Result bundle: `.build/ui-tests/AuditFixes.xcresult`.
- New regressions cover scan-time file identity, same-size replacement, in-place edits, ownership failures, shared group owners, safety changes during revalidation, permission-reset mutual exclusion and quit settlement. App-model cleanup and resets use isolated `AppEnvironment` dependencies and fake mutations.
- See the [audit fix record](audits/2026-10-09/FIXES.md) for release packaging, screenshots and reproduction evidence.

## Earlier feature validation — 9 October 2026

Validated the working tree on Apple silicon, macOS 27.0.1:

- `swift test`: 212 core, app-model, pointer-state, and presentation tests; 209 passed, 3 opt-in performance benchmarks skipped, zero failures. The final graphics-support parsing adjustment also passed all 11 targeted `SystemSnapshotTests`.
- `bash scripts/test-ui.sh`: all 16 native UI tests passed, including the 7 update/recovery flows, 4 Overview cases, and 5 System cases. Sample-data screenshots were reviewed for both themes, unavailable readings, warnings, scrolled details, and the minimum-width layout. A controlled hover/VoiceOver check remains manual.
- `swift build -c release`: passed.
- `bash scripts/build-app.sh release --skip-build`: refreshed `dist/Viper.app`; signature verification and the bundle property-list check passed. This is a local ad-hoc signature, not a notarized distribution build.

The full UI result bundle is `.build/ui-tests/SystemFinalRun.xcresult`. Generated results are local artifacts and are removed by cleaning `.build`. Copies of the previews are in `dist/Overview/` and `dist/System/`; they contain fixture data.

A separate, read-only command-line smoke check of the production System collector ran on this Apple M2 MacBook Air. It returned hardware, battery wear/cycles, 16 GB physical memory, pressure, CPU activity, thermal state, display, startup storage/SMART, and SIP readings. One run took about 0.47 seconds; this is compatibility evidence for this Mac, not a general performance baseline. Its driver did not expose public display brightness, which remained unavailable. The smoke check did not launch the installed Viper app, modify settings, or copy to the clipboard. It is separate from the fixture-only test suite.

## Benchmarks

Opt-in, release only:

```bash
VIPER_RUN_PERFORMANCE_BENCHMARKS=1 swift test -c release --filter Performance
```

See `PERFORMANCE.md` for baselines and `scripts/measure-app.sh` for launch metrics.

## Remaining manual coverage

The automated update tests do not replace a whole-app keyboard and VoiceOver audit, or real package-manager testing on a disposable Mac.

Keyboard navigation:

- Enable Keyboard navigation in System Settings for this manual audit; the automated suite does not toggle this global preference.
- Tab / Shift-Tab cycles the sidebar and page controls; each item shows a focus halo
- Updates list: checkboxes toggle with Space; "Select all" link; review sheet's Update button is the default (Return) and Cancel is Escape
- Cmd-, opens Settings; Cmd-Q quits (in-flight work settles first; waiting items are cancelled)

VoiceOver:

- Sidebar items announce as navigation; the activity tag announces while Viper works
- Update rows expose "Select <name>" on the checkbox; state tags ("Updated", "Interrupted earlier") read after the name
- Overview panel titles announce as headings; the capacity dial announces the available percentage. Category, folder, and activity rows read as combined labels, and saved checks/unverified catalog notices remain distinguishable from confirmed updates.
- System panel titles announce as headings; metric labels include their values. Charge, maximum capacity, memory pressure, unavailable readings, and snapshot time must remain distinguishable. Verify navigation through Refresh/Cancel, Copy report, settings shortcuts, and coverage disclosure.
- The review sheet reads its warning banner before items; progress state ("Updating 2 of 5") announces on change
- Storage map rows announce name, size, and selection state
