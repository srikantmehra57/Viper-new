# Viper improvement backlog

Saved: 8 October 2026
Progress reviewed: 11 October 2026

Ordered by recommended implementation priority. Unchecked items are proposals, not completed work.

The [CleanMyMac-inspired feature roadmap](FEATURE_ROADMAP.md) tracks proposed capabilities. Items 1–8 are implemented (Scan my Mac through Quick tools and favorites). The [9 October audit fix record](audits/2026-10-09/FIXES.md) tracks the cleanup, permission-reset and presentation corrections.

## Priorities

- [x] **1. Show update results as each source finishes.** Display Homebrew and npm results while App Store checks continue. Show each source’s progress and add “Retry failed sources” without repeating successful checks.
- [x] **2. Improve update selection.** Add checkboxes, “Update selected,” and “Ignore this version.” Keep Update all, and clearly show dependency changes during review. App Store catalog notices remain separate from confirmed updates.
- [x] **3. Recover interrupted installs and updates.** Persist plans before execution. After a crash or restart, verify what completed and offer to retry unfinished items after review; do not automatically repeat changes.
- [x] **4. Centralise background-operation control.** Replace scattered busy flags with one operation coordinator. Preserve mutual exclusion, cancellation, quit handling, and per-item safety checks.
- [ ] **5. Measure whole-app performance.** Profile startup, large scans, idle CPU, peak memory, and responsiveness with Instruments. Establish repeatable baselines and track regressions. The existing 4.7× benchmark improvement applies only to largest-file ranking, not the entire app. *Partly done: baselines, a Time Profiler recording, automatic CPU-spike captures, and a redundant hover-redraw fix are in [PERFORMANCE.md](PERFORMANCE.md). Captured bursts involve interface drawing/hover; their exact trigger remains unverified. Still open: controlled pointer-edge reproduction, large-scan responsiveness, animation hitches, and energy measurements.*
- [ ] **6. Add realistic UI and recovery tests.** Cover Update all, permission failures, offline checks, interrupted operations, keyboard navigation, and VoiceOver. Exercise installs and removals only in disposable test environments. *Model tests and an isolated Xcode UI-test host are implemented; all 16 native UI tests passed on 9 October, including 7 update/recovery flows, 4 Overview cases, and 5 System cases. Run them with `bash scripts/test-ui.sh`. Coverage and remaining manual checks are in [TESTING.md](TESTING.md). Still open: Tab/Space navigation, whole-app VoiceOver audit, and real package-manager testing on a disposable Mac.*
- [x] **7. Make Overview actionable.** Replaced navigation tiles with a capacity dial, scan composition, largest/growing folders, an attention panel, and recent activity. One Scan my Mac action opens the combined check; focused checks live on their tool pages. Coverage and timestamps stay visible; saved checks, failed sources, and unverified App Store notices have distinct wording. Both themes and the minimum window width are covered by isolated UI tests.
- [ ] **8. Prepare a distribution build.** Complete Developer ID signing and notarization, then verify the packaged app’s installation and launch experience before sharing widely.

## Completed additions

- [x] **Richer app inventory.** The uninstaller sorts by name, bundle size, team, source, and last-known use. Size measurement can be cancelled. Unknown use stays unknown. Each row opens one uninstall review; paths distinguish duplicate copies. Ignore and the separate component preview were removed on 10 October to simplify the flow. See [FEATURE_ROADMAP.md](FEATURE_ROADMAP.md).
- [x] **App updater discovery.** Update checks can read Sparkle feeds advertised by installed apps. Newer numeric versions are shown with the feed’s origin, macOS compatibility, and whether a public key is recorded. A failed feed stays in source coverage. The action opens the app; Viper does not download or install the update. See [FEATURE_ROADMAP.md](FEATURE_ROADMAP.md).
- [x] **Activity and recovery.** Settings shows one searchable history of installs, updates, removals, quits, and interrupted work. Put back is offered only when a Trash path was recorded. Package changes and quits cannot be rolled back. Copying the list can hide paths. See [FEATURE_ROADMAP.md](FEATURE_ROADMAP.md).
- [x] **Login and background items.** Memory lists launch agents and daemons with owner, source, location, and status. Quitting an app is described separately from stopping it opening again. Unknown owners and an unread launchd list stay unknown. System and machine-wide items are protected. Changes are made in System Settings; Viper does not enable or disable items. See [FEATURE_ROADMAP.md](FEATURE_ROADMAP.md).
- [x] **Exact duplicates.** Storage can search the selected folder for files with the same bytes. Hard links and cloud-only files are skipped. Each group keeps one original. Extra copies show full paths, Quick Look, and an estimated reclaimable size. Removal rechecks identity and hashes the bytes again. See [FEATURE_ROADMAP.md](FEATURE_ROADMAP.md).
- [x] **Large and old files.** Storage can filter retained files by size, type, modification date, and last-opened date. The two dates are labeled separately, and a missing date stays unknown. Age never selects a file. Kept files are remembered in Settings. Quick Look and Finder reveal do not change the file. Cleanup still requires the scanned identity. See [FEATURE_ROADMAP.md](FEATURE_ROADMAP.md).
- [x] **Scan my Mac.** One read-only pass runs storage, junk, leftovers, updates, and system health. Each check can fail or be cancelled on its own. The review counts an overlapping path once and opens the existing review pages for any change. See [FEATURE_ROADMAP.md](FEATURE_ROADMAP.md).
- [x] **Quick tools and favorites.** A ⌘K palette searches a finite registry of existing pages and read-only checks; pinned favorites persist in Settings and appear in the sidebar's Favorites menu. Open actions only navigate — each page's own on-appear loads are unchanged and opening never forces an extra scan. Scans and checks dispatch to the same methods the pages use, so existing gates, blockers and review sheets still apply. See [FEATURE_ROADMAP.md](FEATURE_ROADMAP.md).
- [x] **Per-target update results.** Every streamed check batch is authoritative for its source target: an empty or failed result clears that target's stale offers and notices while unrelated results stay. Retrying a failed source can retire what it previously found.
- [x] **Cleanup and privacy audit corrections.** Storage cleanup preserves scan identity, incomplete app inventory keeps leftovers, permission resets join operation coordination, and empty cleanup reports retain coverage/kept details. Selection help follows settings; saved-update continuity and contextual accessibility labels are improved. [Fix record and regression results](audits/2026-10-09/FIXES.md).
- [x] **System hardware and health page.** Added on-demand hardware/GPU, battery health/cycles/charge, memory/pressure, CPU/thermal state, displays/supported brightness, startup storage/SMART, macOS/security/uptime, and network-path readings. Both themes, explicit unknowns, cancellation, retained snapshots, and redacted report copying are implemented and tested. Scope, design, source rules, and limitations are saved in [SYSTEM.md](SYSTEM.md).

## Later features

- [ ] **Storage-growth history.** Extend the existing latest-versus-previous scan comparison with retained history and a timeline of changes.
- [x] **Searchable activity history.** Settings shows install, update, removal, quit, and interrupted outcomes with filters. Put back is offered only when a Trash path was recorded. Package changes, quits, and permission resets cannot be rolled back. Copied history can hide paths.
- [ ] **More command-line inventory sources.** Add pipx and cargo discovery, with clear ownership and source labels. Define and validate any mutation support separately.

## Recommended starting point

Feature-roadmap items 1–8 are implemented: Scan my Mac, large and old files, exact duplicates, login and background inventory, searchable activity, Sparkle feed discovery, richer app sorting, and quick tools/favorites. CPU spikes have been captured and a redundant hover publication was fixed. Still open: controlled pointer-edge reproduction, large-scan responsiveness, the keyboard/VoiceOver audit, and Developer ID signing. Real package-manager mutation tests need a disposable Mac.

## References

- [Backend performance review](PERFORMANCE.md)
- [Architecture and safety model](ARCHITECTURE.md)
- [Apple: Performance and metrics](https://developer.apple.com/documentation/xcode/performance-and-metrics)
- [Apple: Notarizing macOS software before distribution](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)
