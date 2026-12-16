# Viper feature and functionality roadmap

Reviewed 11 October 2026. Items 1–8 below are implemented. Items 9–12 are still proposals. Audit fixes are documented separately in [the fix record](audits/2026-10-09/FIXES.md). Effort is relative (S/M/L/XL), not a delivery estimate.

## Features worth adapting from CleanMyMac

The comparison uses current MacPaw documentation, primarily its MacPaw Store/Setapp editions. App Store availability differs. Competitor documentation establishes feature presence, not effectiveness, safety, or performance superiority. See the [original comparison](audits/2026-10-09/REPORT.md) for Viper’s current coverage and [MacPaw’s edition matrix](https://macpaw.com/support/cleanmymac/knowledgebase/missing-features).

| Order | Proposed feature | What Viper should deliver | Effort | Completion criteria |
| --- | --- | --- | --- | --- |
| 1 | **Scan my Mac** | One read-only entry for storage, junk, leftovers, updates and system health, with per-check progress and a consolidated review. Adapt the combined journey from [Smart Care](https://macpaw.com/support/cleanmymac/knowledgebase/smart-care). | M | Each check can fail or be cancelled independently; incomplete coverage stays visible; overlapping items are counted once; changes still require an explicit reviewed plan. |
| 2 | **Large and old files** | Extend Storage with date, size and type filters, Finder reveal, Quick Look and persistent exclusions. CleanMyMac has [Large & Old Files](https://macpaw.com/support/cleanmymac/knowledgebase/missing-features). | M | Clearly distinguish modification date from last opened date; unknown dates remain unknown; personal files are never selected by age alone; retain scan identity through cleanup. |
| 3 | **Exact duplicate finder** | Group equal-size files, then hash candidates in user-selected folders. Show full paths, previews, retained originals and estimated reclaimable allocation. CleanMyMac exposes a [Duplicate Finder](https://macpaw.com/support/cleanmymac/knowledgebase/my-tools). | L | Exclude hard-link aliases and online-only placeholders; verify bytes before offering removal; keep at least one copy; revalidate identity; support cancellation and bounded memory. Start with exact duplicates, add similar photos later. |
| 4 | **Login and background items** | Inventory owner, source, location and current status; deep-link to macOS controls first. Add persistent changes only when supported and recoverable. These are distinct [CleanMyMac tools](https://macpaw.com/support/cleanmymac/knowledgebase/my-tools). | M for inventory; L for changes | Explain the difference between quitting now and preventing future launch; unknown ownership stays explicit; system items are protected; each persistent change has a review and recovery path. |
| 5 | **Unified activity and recovery** | Turn existing install/update/removal journals into a searchable timeline with date, app, outcome, logs and “Put back” where supported. Borrow the discoverability of [My Activity](https://macpaw.com/cleanmymac/whats-new), using Viper’s own operation evidence. | M | Show partial/failed/interrupted work; never promise rollback for package updates or permission resets; only offer restoration when a recorded Trash location exists; redact exported paths when requested. |
| 6 | **Broader Mac-app update discovery** | Add verified Sparkle/vendor feed discovery alongside Homebrew/npm and the separate App Store notices. CleanMyMac lists [custom and Sparkle updates](https://macpaw.com/support/cleanmymac/knowledgebase/missing-features). | L for discovery; XL for installation | Show provenance, version compatibility and failed-source coverage. Open the app’s updater initially; downloaded installation requires independent signature/provenance validation and disposable-Mac tests. |
| 7 | **Richer app inventory** | Sort by size, vendor, source and last-known use; inspect associated files in the uninstall review. Paths distinguish duplicate copies. Ignore and the separate component preview were removed on 10 October 2026. | M | Unknown use history never means unused; measuring size is cancellable; shared resources retain ownership evidence; no automatic uninstalls. |
| 8 | **Quick tools and favorites** | A searchable command palette and optional pinned actions for existing pages, scans and review flows. Inspired by [My Tools](https://macpaw.com/support/cleanmymac/knowledgebase/my-tools). | S–M | Keyboard accessible, contextual labels, no mutation without review, and no mandatory extra scan before opening a tool. |
| 9 | **Cloud-aware storage review** | First label local bytes, cloud-only files and sync ownership. Later introduce provider-supported “remove local download” separately from cloud deletion. [Cloud Cleanup](https://macpaw.com/support/cleanmymac/knowledgebase/cloud-cleanup) covers iCloud Drive, Google Drive, OneDrive and Dropbox. | L–XL | Never imply that deleting a synced file affects only this Mac; no downloading placeholders just to scan them; offline/auth failures preserve files; provider-specific consent and recovery rules. |
| 10 | **Browser privacy cleanup** | Per-browser/profile review of selected history, cookies and caches, with explicit sign-out consequences. CleanMyMac offers [privacy-item cleanup](https://macpaw.com/support/cleanmymac/knowledgebase/privacy). | L | Closed-browser checks, profile/version compatibility, live identity validation and clear irreversible effects. Passwords, bookmarks and sessions remain excluded by default. |
| 11 | **Targeted troubleshooting tools** | Guided DNS-cache flush or Spotlight reindex for a specific problem, with eligibility checks, logs and expected disruption. CleanMyMac provides [maintenance tasks](https://macpaw.com/support/cleanmymac/knowledgebase/maintenance-tasks). | M–L | Supported OS/hardware checks; no automatic maintenance bundle; privilege and cancellation handling tested in isolation; no generic speed-up promise. |
| 12 | **Optional health alerts** | Extend the existing System/Menu surfaces with opt-in low-space, pressure and battery-service alerts. CleanMyMac’s [Menu includes monitoring and alerts](https://macpaw.com/support/cleanmymac/knowledgebase/missing-features). | M–L | Measured signals, configurable thresholds, deduplication, low sampling cost, clear unknowns and a complete off switch. Benchmark idle CPU and energy first. |

## Functionality improvements within Viper

These build on existing features rather than expanding the maintenance scope.

| Priority | Improvement | Expected result / acceptance check |
| --- | --- | --- |
| Next | **Actionable warnings** | Overview’s partial-scan, failed-source and interrupted-work notices open the exact coverage, retry or recovery view. Preserve the saved timestamp during navigation. |
| Next | **Explain what is safe to remove** | Friendly owner names alongside exact paths, reason for eligibility, rebuild cost, shared ownership and retained-item reason. The text must reflect current settings and evidence. |
| Next | **Keyboard and VoiceOver coverage** | Complete Tab/Shift-Tab/Space/Return/Escape flows across review and confirmation screens. Measure both themes’ contrast and test minimum window size; contextual labels alone do not complete accessibility validation. |
| Next | **Reliable release packaging** | Finish Developer ID signing/notarization and install/launch tests. Test real Homebrew/npm updates, uninstalls and failures only on a disposable Mac. Existing local ad-hoc builds are development artifacts. |
| Next | **Measured responsiveness** | Profile large scans, cancellations, repeated navigation, hover rendering and idle energy; track peak memory and elapsed time. Reuse bounded inventory snapshots where safe, while retaining final ownership validation. |
| Soon | **Persistent exclusions** | “Keep this item” and folder exclusions with visible scope, editable settings and a reset action. Respect exclusions in combined scans and future duplicate searches. App-wide ignore was removed from Uninstaller in favor of one review flow. |
| Soon | **Better scan recovery** | Preserve the last completed report when a refresh fails, show the failed attempt separately, and require a fresh identity check before acting on any retained result. |
| Soon | **More useful operation results** | Show selected, moved, kept, failed and restored counts separately, with reasons and links. “Moved to Trash” is not “space reclaimed”; report actual capacity independently. |
| Later | **Storage-growth history** | Retain bounded per-folder history with coverage and timestamps; comparisons of incomplete scans must not be shown as exact growth measurements. |
| Later | **Developer cleanup depth** | Better ownership and rebuild-cost explanations for package caches, local AI models, simulators and build outputs. Keep active projects, running services and expensive model downloads out of default selection. |

## Deliberately lower priority

- **Malware detection:** a separate security product investment requiring a maintained engine, threat intelligence, quarantine, false-positive handling and independent validation. CleanMyMac advertises malware tooling; Viper’s security-settings display is not a substitute. [MacPaw feature reference](https://macpaw.com/support/cleanmymac/knowledgebase/my-tools).
- **Email account cleanup/unsubscribe:** broader account permissions and deletion semantics, with weaker fit to Viper’s current developer audience. CleanMyMac added Gmail cleanup in its [release notes](https://macpaw.com/cleanmymac/whats-new).
- **Similar-photo ranking:** useful after exact duplicates, but visual similarity must never be treated as identical content. Start with previews and manual selection.
- **Screen Cleaning Mode:** a small convenience feature, documented in [CleanMyMac’s release notes](https://macpaw.com/cleanmymac/whats-new); lower value than reliable cleanup and better file discovery.
- **Blanket RAM purging, automatic snapshot thinning and binary/language stripping:** poor initial fit. Preserve Viper’s pressure-based process guidance and explicit review model. Even MacPaw limits RAM freeing to Intel and periodic scripts to macOS 13 or earlier in its [maintenance documentation](https://macpaw.com/support/cleanmymac/knowledgebase/maintenance-tasks).

## Suggested delivery sequence

Done: audit corrections, Scan my Mac, large and old files, exact duplicates, login and background inventory, searchable activity, Sparkle feed discovery (open the app; do not download the update), richer app sorting, and quick tools and favorites (⌘K palette, pinned favorites, read-only checks).

Still open:

1. Finish accessibility, performance, and distribution readiness checks.
2. Assess cloud accounts, browser data, and optional monitoring as separately scoped projects.

Keep Viper’s reviewed Homebrew/npm workflows, developer catalog and dev-server inspection central. Adapt useful interaction patterns and functionality; create original UI and wording.
