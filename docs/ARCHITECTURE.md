# Architecture

Viper is a single-process native macOS app built from two SwiftPM targets:

| Target | Kind | Responsibility |
| --- | --- | --- |
| `ViperCore` | library | All domain logic: scanning, inventory, ownership/removal policy, planners, executors, package providers, catalog, journals, process execution. No SwiftUI. |
| `Viper` | executable | SwiftUI app: window, menu-bar item, pages, design system, and the `AppModel` coordinator that calls into `ViperCore`. |
| `ViperCoreTests` | tests | XCTest suites for `ViperCore`, using temporary fixture directories and injected executors. |
| `ViperAppTests` | tests | App-model and presentation behavior, with isolated state and fake external operations. |

There are no third-party dependencies, no helper tool, no daemon, and no login item.

```mermaid
flowchart TB
  subgraph Viper["Viper (app target)"]
    App["App/ViperApp<br/>window · menu bar · AppDelegate"]
    Views["Features/*View<br/>SwiftUI pages"]
    Model["App/AppModel (@MainActor)<br/>+ Features/*Model extensions"]
    DS["DesignSystem<br/>Palette · controls · progress"]
    Paths["App/AppPaths · App/AppSettings"]
  end
  subgraph Core["ViperCore (library)"]
    Scan["Storage · Inventory · Memory · System<br/>read-only scanners"]
    Plan["Removal · Catalog · Packages<br/>planners + policy"]
    Exec["UninstallExecutor · CleanupExecutor<br/>PackageProvider · MemoryStopper"]
    Journal["RemovalJournal · InstallJournal<br/>MemoryJournal · JournalStore"]
    Run["Support/CommandRunner<br/>posix_spawn, fixed argv"]
  end
  App --> Views --> Model
  Views --> DS
  Model --> Paths
  Model --> Scan & Plan & Exec & Journal
  Scan --> Run
  Exec --> Run --> Tools["brew · npm · tccutil · launchctl · system_profiler"]
  Exec --> Trash[(Finder Trash)]
  Journal --> Disk[(~/Library/Application Support/Viper)]
```

## Application lifecycle

1. `ViperApp` (`Sources/Viper/App/ViperApp.swift`) creates one `AppModel`, a single `Window` with id `main`, and an optional `MenuBarExtra`.
2. `AppModel.init` loads `AppSettings` from `UserDefaults` (`viper.settings`) and applies the theme. It then reconciles unfinished removal transactions and quarantines unreadable journals, so any interrupted change is reported at launch. It loads the last two scan summaries, saved update-check summary, and install/update journal for Overview, probes Full Disk Access (for display only), and starts observing app launch and activation for the Memory usage history.
3. Pages load data on demand when shown. Nothing scans at launch.
4. Quitting is handled by `AppDelegate.applicationShouldTerminate`. Waiting installs and updates are cancelled. A removal, update, or install that is already running finishes and records its outcome before the app terminates. Permission resets also finish before termination. Update and system checks are cancelled and allowed to unwind first. By default, closing the last window quits the app (Settings → close behaviour).

## Module map

### App target (`Sources/Viper`)

| Folder | Contents |
| --- | --- |
| `App/` | `ViperApp` (scene, commands, bottom tab strip, root view), `AppModel` (shared published state, scan/inventory/update-check orchestration, `Page` enum, `bytes(_:)`), `AppSettings` (Codable settings, theme choice), `AppPaths` (every on-disk file location). |
| `DesignSystem/` | One "edge glow" look: a black canvas, white SF type, hairline surfaces, and colour only as light. `Theme.swift` (`Palette` tokens, `EdgeGlow` and `LightPool`, native Liquid Glass helpers `LiquidGlassContainer`, `liquidGlass()` and `glassSurface(in:)` (glass on macOS 26+ for floating controls: secondary buttons, chips, segmented tracks, the tab strip; content cards stay solid), the shared surface `GlassBackground`, `Card`, capsule `GlowButtonStyle`, tags, headings, `HairlineGlyph`), `CareKit.swift` (the `CareSection` map from tab-strip sections to `Page`s and their light colours, `SectionBackdrop`, the ringed hero glyph, the round white `BigActionButton`, `BigFigure`, `InfoCard` rows and `ResultTile`, `SectionPage`/`HeroStack` scaffolding, and the one-time change-consent sheet), `PageKit.swift` (the one structure every list and detail page uses: `PageContainer`, `BackLink`, `PageToolbar`, `SectionHeader`, `ListSection`/`ListCard` with `.listRow()` rows, `RowGlyph`/`RowText`/`RowValue`, `StatsCard`, `Footnote`; a section's Review details replaces its hero with a detail page and a back link), `Controls.swift` (search field, checkbox, `ViperSwitchStyle`, select, chips, tabs, disclosure), `ProgressViews.swift` (activity bar, operation progress, queue lines, `ScanPulse`). The old Space/Website theme choice is still decoded from settings but no longer changes anything. |
| `Features/SmartCare` | Home screen. One Scan runs the five read-only Scan my Mac checks, shows four result tiles (cleanup, updates, health, large files), and one Run cleans the ticked junk and leftovers and installs the ticked updates. `SmartCareModel` only chains the existing reviewed actions (`cleanSelected`, `applyUpdates`); every executor recheck still runs. |
| `Features/Scan` | The Scan my Mac checks behind Smart Care (`MacScanModel`) and the per-check technical report shown under Smart Care's "Scan details" (`MacScanSection`). |
| `Features/Applications` | `ApplicationsHub` joins Uninstall, Updates (with an `UpdatesHome` face), and Get apps under one tab. |
| `Features/Overview` | `OverviewContent` derives display data from saved scan and update summaries. |
| `Features/System` | On-demand hardware/health dashboard. Memory and startup space appear only as summary tiles; the memory breakdown lives on Memory and volume capacity on Overview. It also has refresh/cancellation, coverage notes, and explicit report copying. `SystemModel` keeps the last successful snapshot in memory. |
| `Features/Storage` | Folder scan results, space map, largest and old files, and an exact-duplicate search. Duplicate removal keeps one original and rechecks identity and bytes. |
| `Features/Uninstaller` | App and tool list (`UninstallerView`), review sheet (`UninstallSheet`), `UninstallModel` (planning, execution, put back, journal recovery). |
| `Features/Cleanup` | Junk & Leftovers page, the shared review list, action bar, and result card (also used by Storage's large-file cleanup), and `CleanupModel`. |
| `Features/Memory` | Memory page and `MemoryModel` (sampling, the 5-second live refresh while visible, stopping, `SignatureCache`). Also a read-only login and background inventory that opens System Settings instead of changing launchd. |
| `Features/Updates` | Updates page and `UpdatesModel` (serial update queue, install-journal entries). |
| `Features/Privacy` | Privacy shortcuts (`PrivacyCategory`), per-app permission reset, `PrivacyModel`. |
| `Features/Discover` | Catalog browser, detail, review and prerequisite sheets, install queue, `InstallModel`. |
| `Features/Settings` | Settings page, including removal history and journal recovery cards. |

### Core library (`Sources/ViperCore`)

| Folder | Key types |
| --- | --- |
| `Storage/` | `StorageScanner` (cancellable traversal with progress; skips symlinks, other volumes, and cloud-only files; deduplicates hard links), `DuplicateFinder` (size groups, then bounded hashing), `ScanResult`, `StorageMapItem`, `VolumeCapacity`, `StoredScanSummary`. |
| `Inventory/` | `AppInventory` (app bundles in `/Applications`, `/System/Applications`, `~/Applications`), `CommandLineInventory` (Homebrew formulae/casks, global npm per runtime). |
| `Removal/` | `RemovalPolicy` (protected paths), `RemovalModels` (`FileIdentity`, `RemovalSignature`, `RemovalItem`, …), `UninstallPlanner`, `UninstallExecutor` (Trash moves, package removal, put back), `Cleanup.swift` (`JunkScanner`, `LeftoverScanner`, `StorageCleanup`, `CleanupExecutor`), `OpenFiles` (libproc open-file check), `RemovalJournal` (history plus write-ahead `RemovalTransaction`s). |
| `Catalog/` | `Catalog` schema and validation, `BuiltInCatalog` (JSON compiled into the binary), `InstallPlanner`, `InstallJournal`, `CatalogMetadataCache`. |
| `Packages/` | `PackageProvider` (detect runtimes, metadata, install, verify), `UpdateChecker` (brew/npm outdated, iTunes Search for App Store apps), `Maintenance.swift` (`PackageUpgrade`, `ReviewedChangePolicy`, `PermissionReset`). |
| `Memory/` | `ProcessInventory` (process samples via libproc), `SystemMemory` (VM statistics, pressure), `MemoryAdvisor` (pure decision logic), `MemoryStopper` (re-verified quit/SIGTERM/SIGKILL), `MemoryJournal`, `AppUsage`/`UsageHistory`. |
| `System/` | `SystemReader` (bounded concurrent collection), `SystemProfileParser` (allowlisted JSON), `SystemSnapshot` and measurement types, `SystemHealth` (measured concerns, missing coverage, redacted report). |
| `Support/` | `CommandRunner` (posix_spawn with a process group, allowlisted environment, timeout, descendant tracking), `ShellEnvironment`, `ExternalLink` (URL allowlist), `OperationProgress` (parses package-manager output into phases), `JournalStore` (shared quarantine/strict-read helpers). |

## Data and state flow

- **Faces and details.** Every section (`*Home` views) leads with a hero: one big number and one round button. The full technical view for that section (the original page) sits under "Review details" (`AppModel.expandedDetails`); inside it `PageHeading` shrinks to its action buttons.
- **Consent.** `allowReviewedChanges` still defaults to off. The first button that would change something calls `withChangeConsent`, which shows `ChangeConsentSheet` once and then runs the action; Settings can switch it back off.
- **State** lives in one `@MainActor final class AppModel: ObservableObject`. Each feature file extends it (for example `extension AppModel` in `CleanupModel.swift`) and owns a slice of published state (`CleanupState`, `MemoryState`, `UninstallSession`, the install and update queues). Views read the model through `@EnvironmentObject`. There is no other state store.
- **Work** runs in `Task.detached(priority: .utility)` or a plain `Task`. Results are assigned back on the main actor. Long tasks are kept in `*Task` properties so they can be cancelled.
- **Mutual exclusion** lives in `OperationCoordinator` (`AppModel.operations`). Callers check `blocker(for:)` and pair `startOperation`/`endOperation` on every exit path. Published busy flags and computed convenience gates reflect that coordinator; a new operation must join its blocking rules.
- **Storage cleanup** retains file identity and mutation metadata from the scanner’s existing `lstat`. Candidate construction requires that original identity and allocation to match; a missing identity is ineligible. Cleanup checks identity again after asynchronous ownership/safety checks, before moving an item.
- **Leftover ownership** requires a complete application-folder inventory at scan and execution time. Missing coverage retains candidates with an explanation; a thrown recheck cannot become an empty “no owners” list. Exact shared-group entitlements, running apps and Launch Services matches are rechecked.
- **Permission resets** are tracked mutations (`.permissionReset`) with duplicate/busy guards, a last-moment safety check and quit settlement. `AppEnvironment` injects reset, Trash, inventory, running-app and fixture-directory dependencies for isolated tests.
- **Settings** (`AppSettings`) are saved to `UserDefaults` on every change. Turning reviewed changes off, or finding an unreadable journal, cancels waiting installs and updates (see `AppModel.settings.didSet`).
- **Uninstall reviews** register `.uninstallReview` and use `AppEnvironment` for inventory, home paths, Trash, and package removal. They use already-loaded tool coverage instead of starting another package scan. Missing or failed app/tool coverage offers only the app/package, with a note explaining why related data is kept. Read-only, busy, and journal blockers render inside the review. Automatic selection includes only exact caches/logs without warnings; preferences and app data need explicit selection.

Typical removal flow (Uninstaller, Junk, Leftovers, Storage cleanup):

```mermaid
sequenceDiagram
  participant V as View
  participant M as AppModel extension
  participant P as Planner / Scanner (Core)
  participant J as RemovalTransactionRecorder
  participant E as Executor (Core)
  V->>M: scan / review
  M->>P: build plan (identity + fingerprint per item)
  P-->>M: items with evidence, warnings, confidence
  V->>M: confirm selection
  M->>J: write plan before first change (fails closed)
  loop each item
    M->>E: execute(item)
    E->>E: re-check safety switch, running apps, identity, fingerprint
    E-->>J: record outcome
  end
  M->>M: append RemovalJournal entry, refresh inventory
```

## Overview data

Overview displays current volume capacity separately from the last completed scan. Category totals and largest folders describe that saved scan's location, timestamp, and coverage; they are not a whole-disk estimate. Growth compares two saved scans of the same location, including lower-bound and incomplete-coverage labels.

Only a recent in-memory update report offers confirmed updates for review. A saved summary is labelled as a past check; failed source checks and App Store catalog notices remain separate from available updates. Recovery details stay above the dashboard. The activity panel merges the latest scan/check with bounded install/update history and preserves failure outcomes.

The dashboard has no refresh timer or automatic scan. Its single primary Scan my Mac action runs the coordinated five-check flow in place, above the dashboard panels; focused storage scans and update checks remain on their tool pages. Charts use stored aggregate data. Panels stack at narrower widths and share both existing themes.

## System snapshots

System loads when its page opens; it does not run a profiler at launch or poll in the background. `AppEnvironment.readSystem` and `copySystemReport` isolate collection and clipboard effects for tests. The model runs collection off the main actor, registers `.systemCheck`, cancels on navigation/quit, and preserves the previous snapshot and its timestamp on failure. This read can coexist with other operations, but duplicate System reads and a settings reset are blocked until it settles.

`SystemReader` concurrently samples CPU counters, reads a bounded `system_profiler -json -detailLevel basic` report, and observes a local `NWPathMonitor` path. Public Mach/IOKit/CoreGraphics APIs supply memory, pressure, charge, and online display readings. CPU activity uses deltas across all cores; RAM uses binary memory units while storage uses Finder-style decimal units. Startup capacity reads `/` once rather than adding shared APFS volumes. Public display brightness is matched by display identity and stays unavailable if unsupported or ambiguous.

Only allowlisted fields enter `SystemSnapshot`; raw profiler data, serial numbers, UUIDs, user names, and network addresses are not retained or persisted. Copy report is explicit and carries the snapshot time, unavailable readings, and diagnostic limits. Known thermal/pressure/battery/drive/security states drive concern messages; missing signals are never treated as healthy. There is no temperature/fan sensor access, private API, privileged helper, or macOS-update control. The complete scope and source rules are in [SYSTEM.md](SYSTEM.md).

## Safety model

These rules are enforced in code and covered by tests. Preserve them.

1. **Read-only default.** `AppSettings.allowReviewedChanges` is `false` until the user enables it. Executors call `reviewedChangesAreAllowed()` before each item, not only at confirmation.
2. **Policy before selection.** `RemovalPolicy` blocks system roots, the home root, other users, credentials and sensitive settings, and symlink escapes. System apps, Viper itself, apps outside the application folders, Homebrew dependency formulae, and npm's bundled tools are never offered.
3. **Identity and fingerprint revalidation.** `FileIdentity` (device, inode, mode, size, and modification/change times via `lstat`) and `RemovalSignature` are captured at review. `RemovalSignature` is a bounded recursive metadata fingerprint, capped at 200,000 entries. Any change before the Trash move skips the item. The metadata fingerprint does not read contents. Duplicate cleanup separately verifies the identity and SHA-256 digest of both the selected copy and the retained original before each move.
4. **Trash only.** App bundles use `NSWorkspace.recycle` for Finder-style authorization and a recorded Trash location; related files and cleanup use `FileManager.trashItem`. Put Back checks the identity recorded after the Trash move and requires an empty original path. Older records without identity require manual review in Finder. Restore counts as a mutation until its history write finishes. Viper never empties the Trash.
5. **Packages via their own manager.** `brew uninstall|install|upgrade` and `npm uninstall|install --global <name>@<version>` are run through `CommandRunner` with validated names and no force flags. The result is verified against the provider's inventory afterwards.
6. **Write-ahead journal.** `RemovalTransactionRecorder` persists the plan before the first mutation and each outcome after it. An incomplete record or failed history append prevents finalization. History and the transaction share an ID so relaunch can recognize a committed move even if the final transaction write was interrupted. Journals are atomically replaced and fsynced, with mode `0600` in a `0700` folder. An unreadable journal is quarantined and blocks all changes until it is marked reviewed in Settings.
7. **Process safety.** `CommandRunner` never uses a shell. It runs with an allowlisted environment (`SSH_AUTH_SOCK` is deliberately dropped) and its own process group. On cancel or timeout it signals the group and every recorded descendant. If a descendant survives, it reports `CommandError.unsettled`.
8. **Memory stops are re-verified.** Before any signal, `MemoryStopper` re-checks each process's pid, start time, path, and owner, so a recycled pid is never signalled. macOS processes, `KeepAlive` launchd jobs, Viper and its ancestors, the frontmost app, and frequently used apps are never offered.
9. **Links are allowlisted.** `ExternalLink` opens only `https` URLs (no userinfo), `macappstore://` App Store item links, and the compiled System Settings destinations.
10. **The catalog never supplies commands.** Entries are validated at load: exact Homebrew tokens (no taps), npm names (no versions or URLs), and HTTPS sites. Installs use fixed argument arrays and only metadata fetched during the current review can authorize one.

## Persistence

All locations are defined in `Sources/Viper/App/AppPaths.swift`.

| File | Location | Purpose |
| --- | --- | --- |
| Settings | `UserDefaults`, key `viper.settings` | JSON-encoded `AppSettings`. Corrupt data restores defaults and tells the user. |
| `removal-transactions.json` | Application Support/Viper | Write-ahead removal plans and per-item outcomes. Used for crash recovery. |
| `removal-journal.json` | Application Support/Viper | Removal history shown in Settings. |
| `install-journal.json` | Application Support/Viper | Install and update outcomes. |
| `memory-journal.json` | Application Support/Viper | Stopped processes; something that comes back within a day isn't offered again. |
| `app-usage.json` | Application Support/Viper | Local launch/activation counts used by the memory advisor. Saved at most every 30 s and on quit. |
| `scan-summary.json` | Application Support/Viper | Last storage scan summary for Overview and the menu bar. |
| `scan-summary-previous.json` | Application Support/Viper | Previous scan of the same location, for folder growth. |
| `update-summary.json` | Application Support/Viper | Saved update-check counts and failures; never authorizes an update. |
| `catalog-metadata.json` | Caches/Viper | Homebrew/npm availability cache. Display only; it never authorizes an install. |

Scan results, inventories, and System snapshots are kept in memory only.

## External integrations

| Integration | How | When |
| --- | --- | --- |
| Homebrew | `brew` found by `UpdateChecker.brewExecutables()`; metadata (`info --json=v2`), inventory (`list --versions`), outdated checks, `install`/`upgrade --formula\|--cask`, `uninstall` | On user action only |
| npm | Every detected `npm` runtime; `ls --global --json`, `view`, `outdated --global`, `config get registry`, `install --global name@version`, `uninstall --global` | On user action only |
| App Store | iTunes Search API by bundle id; results open `macappstore://` | Update check only |
| System Settings | `x-apple.systempreferences:` deep links (allowlisted) | Privacy buttons and System's Battery/Display shortcuts |
| System information | `system_profiler` with fixed data types and arguments; public Mach, IOKit, CoreGraphics, and Network APIs | Opening System or choosing Refresh; no polling or external network probe |
| TCC | `/usr/bin/tccutil reset All <bundle id>` | Privacy reset, after confirmation |
| launchd | `/bin/launchctl` listing to detect `KeepAlive` jobs | Memory scan |
| Finder / Trash | `NSWorkspace` reveal and app recycling, `FileManager.trashItem`, open Trash | Reveal, uninstall, and cleanup |

## Constraints that shape the design

- **No privileged helper.** Anything that needs root is reported, not forced.
- **No private APIs.** That includes the TCC database.
- **macOS 14 deployment target.** Use only APIs available on macOS 14, or guard them with `if #available`.
- **One window and a main-actor model.** UI updates must happen on the main actor. Heavy work must not run there.
- **Known structural debt.** `AppModel` is a large coordinator. Filesystem effects are static functions, so tests inject at the executor boundary (trash closures, package outcomes) rather than through a fake filesystem. App-model tests isolate persistence and external providers through `AppEnvironment`.
