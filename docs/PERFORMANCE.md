# Backend performance review — 8 October 2026

Reviewed storage traversal, application/package inventory, update checks, catalog lookup concurrency, Memory refresh orchestration, process execution, cleanup revalidation, and journal access. This was a source review with regression tests and a targeted release-mode benchmark; it was not an Instruments profile of a full user session.

## Changes made

| Area | Finding | Change |
| --- | --- | --- |
| Largest-file ranking | Each accepted file required a linear search/insertion into a sorted result array, up to 5,000 entries. Tied sizes repeatedly converted URLs to paths. | Use a bounded heap with cached paths. Accepted entries cost O(log K), with one O(K log K) sort at completion. Keep the same size/path ordering, count limits, and filesystem traversal checks. |
| Command process tracking | The 15 ms watcher walked the command tree and then each previously seen descendant's subtree independently. Deep, overlapping trees repeated the same process queries. | Traverse all known roots with a shared visited set. Each process is inspected once per traversal, including children that have been reparented. Polling frequency and termination checks stay intact. |
| Memory refresh | Window enumeration, Spotlight metadata, ancestor enumeration, and journal reads happened synchronously on the main actor before background sampling began. Sample timestamps were recorded after launchd lookups, distorting the next CPU interval. | Keep AppKit state collection on the main actor; move those additional reads into the existing background task. Record sample completion times before enrichment, use elapsed sampling time, and avoid launchctl probes when no relevant processes exist. |
| Command output | The final `Data(contentsOf:)` could allocate all output before enforcing the 8 MB limit. Periodic URL resource reads could also reuse cached file sizes. | Check live descriptor sizes and read output in bounded chunks with a combined stdout/stderr budget. Oversized results fail before loading the whole file. |

## Validation

- `VIPER_RUN_PERFORMANCE_BENCHMARKS=1 swift test -c release`: **147 tests passed, zero failures**.
- Includes file-ranking equivalence against a complete sort across different orders, tied sizes, and limits from zero through 5,000.
- Includes overlapping-root traversal, reparented children, oversized output, and the existing timeout/process-group termination regressions.
- A graph fixture with 200 overlapping roots and 201 unique processes verifies exactly one inspection per unique process.
- Release benchmark: 20,000 synthetic file records, keeping the largest 1,000. Previous sorted-array implementation: **27.073 ms**; heap implementation including the final sort: **5.719 ms** (about **4.7× faster**). Both produced identical ordered results. One measured run on the development Mac; these are ranking timings, not whole-disk scan timings.
- Release build completed. Build-system warnings referred to stale artifacts at the repository's former location; no source compiler errors were reported.

Reproduce the focused benchmark with:

```sh
VIPER_RUN_PERFORMANCE_BENCHMARKS=1 swift test -c release --filter BackendPerformanceTests/testLargestFileSelectionBenchmark
```

The benchmark is opt-in and has no timing-based pass/fail threshold. Default test runs skip that one timing test but still exercise correctness and resource bounds.

## Further profiling targets

- **Cleanup and uninstall planning:** signatures and allocated-size estimation make separate bounded directory walks. Leftover removal deliberately refreshes ownership per item, and junk removal checks live open files. These can dominate large cleanup batches, but sharing stale snapshots would weaken revalidation. Measure with representative disposable fixtures before combining work.
- **Catalog checks:** concurrency is already capped at four metadata requests. npm registry resolution starts a command per metadata lookup; a refresh-scoped registry lookup could reduce subprocess overhead, provided install-time revalidation remains independent.
- **App Store checks:** requests are deliberately spaced by 3.1 seconds, so this part remains slow with many apps. This review did not remove rate limiting or benchmark network-dependent checks.
- **Startup and journals:** some bounded journal/cache reads and writes still run on the main actor. Moving them requires preserving recovery gates and write ordering; startup responsiveness and disk latency were not measured here.

No actual installs, upgrades, cleanup of user data, or user-process stopping were performed for this review. End-to-end scan time, idle CPU, peak resident memory, energy use, and UI frame latency remain unmeasured; the changes do not establish an app-wide speedup figure.

# Whole-app baselines — 8 October 2026

Measured on an Apple M2 (16 GB), macOS 27.0.1, release build from commit 390b150 plus the uncommitted backlog items 1–4 and 7, with no builds running. Three measurement sessions; repeat the commands below before and after a change and compare on the same Mac.

| Metric | Baseline | How it is measured |
| --- | --- | --- |
| Launch to first visible window | **326 ms** and **335 ms** medians in two 5-launch sessions (range 314–469 ms; first launch of a session is the slowest) | `VIPER_LAUNCH_METRICS=1` prints the time from process start (kernel `p_starttime`) until a window first reports visible occlusion state, plus one run-loop pass. The binary is launched directly, so LaunchServices overhead is excluded. |
| Idle CPU | **0.02 % of one core** in 2 of 3 sessions; **1.79 %** in 1 session | Settle after launch (15 s, or 60 s in one session), then the change in `ps` cumulative CPU time over 60 s, divided by wall time. Overview page with saved settings. |
| Idle memory | **81.5–94.4 MB** physical footprint at the end of the window | `footprint` `phys_footprint`, sampled every 5 s. |
| Peak memory since launch | **126–171 MB** | `footprint` `phys_footprint_peak` at the end of the idle window. |
| Storage scan, app progress pattern | **1,613 ms** median for 20,000 files in 600 folders (1,607–1,651 ms, 5 runs; ≈12,400 files/s); footprint growth median **0 MB**, max **16 MB** per run | Opt-in `ScanPerformanceTests`, synthetic tree in a temporary folder, warm file cache. Progress awaits the main actor every 150 ms, as `AppModel.startScan` does. |
| Storage scan, caller never suspends | Before the fix: **1,630 ms** median; footprint growth **174 MB** per run, **867 MB** after 5 runs. After: **1,656 ms**; growth **0.1 MB**, **24 MB** after 5 runs | Same tree, progress callback that doesn't suspend. With the app pattern after the fix: 1,669 ms, growth 0–1.3 MB. |

The 1.79 % session also showed one 170.6 MB footprint sample during the idle window, against 81–94 MB in the other sessions. The follow-up recordings below captured interface work during later spikes, but did not establish the trigger of this original outlier. An earlier session was discarded because overlapping app instances invalidated it (a bug in the first version of the script, since fixed).

Reproduce:

```sh
bash scripts/measure-app.sh                 # builds the release app; add --skip-build, --runs N, --settle S, --idle S
VIPER_RUN_PERFORMANCE_BENCHMARKS=1 swift test -c release --filter ScanPerformanceTests
```

`measure-app.sh` refuses to run while another Viper is open. It launches the app with your saved settings and terminates it; nothing is installed, removed, or cleaned.

## Findings

- **Scanner memory depended on the caller suspending (fixed).** Autoreleased Foundation objects from the directory enumerator were only released when the scanning task reached a real suspension point. The app was unaffected because its progress handler hops to the main actor. A caller that never suspended held roughly 9 KB per visited item until the scan returned. The traversal loop now drains an autorelease pool for each item, so memory stays flat no matter who calls it. Scan time is unchanged within run-to-run noise.
- **Occasional work after launch (open).** See the 1.79 % session above and the follow-up recordings below.
- Launch time and steady idle CPU and memory are low. Use them as regression baselines, not targets.

## Still measured manually

Responsiveness during large real scans, hangs, and energy use need Instruments with a person driving the UI:

```sh
bash scripts/build-app.sh release
xcrun xctrace record --template 'Time Profiler' --output viper-scan.trace --launch -- dist/Viper.app/Contents/MacOS/Viper
xcrun xctrace record --template 'Animation Hitches' --output viper-hitches.trace --launch -- dist/Viper.app/Contents/MacOS/Viper
```

Scan your home folder during the recording, then open the trace in Instruments and compare hang and hitch counts between builds.

# CPU spike investigation — 9 October 2026

Recorded the same release app on the same Mac, before the pointer-tracker change below. Each run launched one app with saved settings, excluded the first 15 seconds, and had no concurrent build. The desktop was not isolated from pointer activity, so these are settled observations, not proof of uninterrupted idle behavior.

| Recording | Observation after settling | CPU, average of one core | Highest sampled interval | Final RSS |
| --- | --- | --- | --- | --- |
| Time Profiler, 90 s total | 75 s | **0.0133 %** | 0.99 % | 112.8 MiB |
| Plain, first 90 s run | 75 s | **10.4269 %** | 65.98 % | 133.1 MiB |
| Plain, second 90 s run | 75 s | **0.1067 %** | 2.99 % | 93.8 MiB |
| Automatic spike capture, 120 s total | 105 s | **1.0476 %** | 29.12 % | 124.3 MiB |

CPU is the change in cumulative process CPU time divided by actual elapsed time. Interval readings use `ps`'s coarser CPU-time precision and are diagnostic, not frame-latency measurements. RSS is resident memory, distinct from the physical-footprint measurements in the earlier baseline. Sampling and Instruments add overhead; the instrumented launch was 628 ms, compared with 333–344 ms in the plain runs. These figures do not establish a performance improvement.

## Findings and change

- The quiet Time Profiler recording had 1,272 CPU samples. Only 10 ms of sampled CPU occurred after its initial settling period. The usage-history/journal save near 30 seconds accounted for about 5 ms of those samples; it does not explain the sustained bursts in the other runs.
- The quiet trace contained no `potential-hangs` rows. That covers this observation only; it does not establish responsiveness during scans, updates, or interaction.
- Two successful three-second call-stack captures at approximately 81 and 85 seconds in the last run show SwiftUI layout/animation, Core Animation drawing, and AppKit/SwiftUI mouse and hover dispatch. Neither capture shows backend scan or package-manager work. The samples narrow the investigation to interface activity; they cannot distinguish ordinary pointer interaction from an unintended hover loop.
- A source-level inefficiency was verified separately: publishing an unchanged pointer location requests another redraw of the glass sheen. `PointerTracker` now ignores equal positions and repeated exits. Observer tests failed against the previous behavior (10,002 notifications for a stationary-pointer fixture) and verify one notification after the fix, while preserving movement and leave/re-enter transitions. This fix is not evidence that the recorded CPU spike is resolved.

The original recordings are local, ignored artifacts in `.build/profiles/idle-instruments-2026-10-09`, `idle-plain-1-2026-10-09`, `idle-plain-2-2026-10-09`, and `idle-spikes-1-2026-10-09`. Each contains `samples.csv`, `summary.json`, and app/profiler logs; the instrumented directory contains `idle.trace` and exported tables, and the spike directory contains the two sampled call-stack files. Cleaning `.build` removes them.

## Validation after the change

- `swift test`: **189 passed**, three opt-in performance benchmarks skipped, zero failures (192 tests total). Both pointer-state tests failed against the unguarded publisher and passed with the fix.
- Release build and local app packaging passed, followed by signature verification and the bundle property-list check.
- A 90-second recording of the rebuilt app, with 15 seconds excluded, measured **0.0133 %** CPU over 75 seconds and **118.3 MiB** final RSS. No interval reached the spike-capture threshold. Quiet runs also existed before the change, so this does not demonstrate that spikes are fixed.
- That recording's first launch took **600 ms**. Five subsequent sequential launch checks measured **314 ms median**, range **290–321 ms**; the slower observation did not repeat in those checks. Their four-second observation periods were used only for launch timing, not idle baselines.
- The recorder refused overlapping runs and existing output directories, rejected invalid/nonfinite intervals, and displayed its help successfully. An interrupted Time Profiler run preserved its partial trace, metadata and samples, and a process check confirmed that both its app and profiler stopped.

These validation artifacts are in `.build/profiles/idle-after-hover-fix-2026-10-09`, `launch-after-hover-fix-2026-10-09`, and `cancel-guard-verification-2026-10-09`. Binary hashes distinguish the pre-change and rebuilt recordings.

## Repeatable recordings

Build the bundle, then quit Viper. Do not build or run benchmarks during a recording:

```sh
bash scripts/build-app.sh release
python3 scripts/profile-app.py                              # CPU/RSS, 90 s total, 15 s settling
python3 scripts/profile-app.py --capture-spikes --duration 120
python3 scripts/profile-app.py --trace                      # requires full Xcode/Instruments
```

The script does not build. It refuses overlapping Viper instances and existing output directories, records the binary hash, macOS version, hardware model, commit and dirty state, and writes a new timestamped directory under `.build/profiles`. Override `--duration`, `--settle`, `--interval`, or `--output` as needed. The average starts at the first sample after settling and ends at the last sample, using their actual timestamps.

`--capture-spikes` starts a three-second, 1 ms call-stack sample when an entirely post-settling interval uses at least 3 % of one core. It records at most two samples and never overlaps them. `--trace` attaches Time Profiler to the exact app PID. Only processes started by the script are stopped on completion, interruption, or failure. Partial samples and metadata remain if recording is interrupted. The launch uses a small environment allowlist so unrelated tool/account variables are not copied into an Instruments trace. Saved app settings still apply; standard app-usage observation may write its usual history. No scan, update, install, or removal is requested.

For a controlled follow-up, keep the pointer outside the window for a quiet run, then record a separate run holding it near card boundaries. Compare hover work with moving-pointer interaction. Automated pointer-edge verification was unavailable in this session because Viper was not enabled for computer control. Large-scan responsiveness, animation hitches, and energy measurements remain open.

## Duplicate search progress — 13 December 2026

Run `VIPER_RUN_PERFORMANCE_BENCHMARKS=1 swift test -c release --filter ScanPerformanceTests.testDuplicateHashProgressBenchmark` to reproduce the fixture. Five searches use the same temporary directory of 2,000 identical pairs, one pair per size from 1 to 2,000 bytes. Each progress callback crosses to the main actor. Timing includes enumeration, hashing, grouping and sorting, and excludes file creation and SwiftUI rendering.

| Local arm64 release build | Median search time | Range | Hash callbacks per search |
| --- | ---: | ---: | ---: |
| Per-file progress | 564.1 ms | 562–569 ms | 4,000 |
| Throttled progress | 464.5 ms | 464–475 ms | 3 |

The benchmark checks all 4,000 candidates and 2,000 groups. It allows two boundary callbacks plus one per 150 ms of elapsed time. Elapsed time itself has no pass threshold. Intermediate filenames can be skipped, and a single long digest can delay the next update. Cancellation checks still run independently of progress delivery. Whole-app responsiveness and large-file throughput need separate measurements.
