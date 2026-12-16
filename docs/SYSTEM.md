# System page — feature plan and design

Planned: 9 October 2026

## Purpose

Give a Mac owner one readable place to understand their hardware and current system condition. Start with the readings that matter, then explain the detail. The page is a snapshot, not a diagnostic certification or an invented health score.

## Information architecture

1. **Identity and health summary.** Mac model, chip/processor, memory, macOS version, snapshot time, and a short list of measured concerns. Refresh and Copy report are the primary actions.
2. **At-a-glance readings.** Battery wear/condition, memory pressure, CPU activity/thermal state, and startup-volume space. Distinguish a missing reading from a good result.
3. **Battery & power.** Current charge, charging state, power source, macOS-reported condition, maximum capacity, cycle count, remaining-time estimate when meaningful, adapter wattage when reported, and Low Power Mode.
4. **Memory.** A summary tile with the kernel's pressure state and used/total memory. The app/wired/compressed/cache breakdown is shown once, on the Memory page; the copied report still carries the counters.
5. **Processor & hardware.** Model identifier, architecture, CPU core counts, available performance/efficiency core counts, GPU name/core count, Metal support, current CPU activity, and thermal state.
6. **Displays.** Every connected screen, built-in/main display labels, pixel resolution, UI resolution, refresh rate where reported, brightness where the public driver interface exposes it, and automatic-brightness status where reported.
7. **Startup drive.** A summary tile with available space and capacity (the full capacity card is on Overview), plus physical drive model, SSD/media type, connection, file system, and reported SMART state. APFS volumes sharing a container must not be added together.
8. **macOS & connection.** OS/build and kernel versions, reported uptime, boot mode, System Integrity Protection where reported, and current local network path. Connected to a network does not imply verified internet access.
9. **Reading coverage.** Explain missing/unsupported values and collection failures. Provide relevant Battery/Display settings shortcuts and Apple's diagnostic guidance; do not modify hardware settings.

## Visual direction

- Continue the native design language of the redesigned Overview, including Space and Website palettes.
- A restrained device illustration and large model name anchor the page; coloured status cards make the important facts easy to scan.
- Use battery and memory bars as meaningful visuals, not decoration. Labels always accompany colour.
- Group detail in a balanced two-column grid, stacking at narrow window widths. Keep long model names and status messages readable.
- No decorative looping animation, polling spinner, or continuously moving chart. Respect Reduce Motion and expose headings/combined metric labels to accessibility.
- Keep hardware terminology inside the detail panels. Explain health conclusions in plain language.

## Accuracy rules

| Reading | Source and interpretation |
| --- | --- |
| Hardware / GPUs / detailed displays / battery wear / storage / OS detail | Apple's `system_profiler`, JSON, fixed data types and arguments. Parse known fields defensively; retain no raw report or serial/UUID/account fields in app state. |
| Battery charge and power state | Public IOKit Power Sources API, restricted to an internal battery. UPS/accessory batteries are not the Mac's battery. Current/max capacities represent charge, never battery wear. |
| Maximum capacity / cycles / condition | Preserve macOS-reported health information. Never infer maximum capacity from a normalised 100-point charge scale. Unknown or absent capacity stays unavailable. |
| Brightness | Public `IODisplayGetFloatParameter`, matched to the correct display. Do not substitute a guessed value or use private DisplayServices/CoreDisplay APIs. Apple silicon and external displays may not expose a percentage; show that limitation and a Display settings action. |
| CPU activity | Two aggregate kernel tick samples over a stated interval, normalised to 0–100% across all cores. The first cumulative counter is not a current CPU percentage. |
| Memory | Mach VM counters plus the kernel pressure reading. A failed pressure read stays unknown; it must not become Normal. RAM is formatted in binary memory units so 16 GiB of installed hardware displays as the familiar 16 GB; storage retains Finder-style decimal units. |
| Thermal state / Low Power Mode | `ProcessInfo` public API. Thermal state is not CPU temperature or fan speed. Do not invent Celsius readings. |
| Startup space | `VolumeCapacity.read(at: /)`, using Finder-style available space including purgeable data. Independent of the selected Storage scan folder. |
| Network | Public Network framework path status/type only. No probe packets, SSID, IP/MAC address, or network-quality claim. |

Cycle limits vary by Mac model, so a generic 1,000-cycle replacement rule is inappropriate. An idle CPU, high RAM usage, high brightness, or the use of swap is not by itself a hardware-health failure. Service warnings come from the reported condition, pressure, thermal state, or failing disk status. Space below 10% is labelled as a storage recommendation, not a device diagnosis.

## Collection, performance, and lifecycle

- Load only when the System page is opened. Explicit Refresh collects a new snapshot; there is no background poll or launch-time profiler.
- Run collection off the main actor. Sample CPU while the bounded profiler runs; release Mach/IOKit resources on all paths.
- Use the existing command runner's fixed executable/argv, timeout, output bound, and cancellation handling. Preserve partial data if one source cannot be read.
- Keep the last successful snapshot visible during refresh or a failure and label its time. Never label old data as live.
- Register a read-only `systemCheck` with `OperationCoordinator`, block duplicate checks, cancel when leaving the page or quitting, and end on every exit path.
- Tests inject a system-reader closure and a clipboard closure through `AppEnvironment`. Normal tests must not execute real system commands, change display brightness, or copy to the user's clipboard.
- The app stores no raw hardware report and persists no system telemetry. Copy report is explicit, includes the snapshot time/limitations, and excludes serial numbers, UUIDs, account/network identifiers.

## Verification plan

- Parser fixtures: Apple silicon and Intel; internal battery versus desktop/UPS; Normal versus Service Recommended; missing/malformed values; charge versus health; multiple displays; unsupported brightness; shared APFS capacity; unknown SMART and security values.
- Calculation tests: CPU deltas and wrap/reset handling, optional pressure, concern rules, and report redaction.
- Model tests: deduplication, cancellation, no launch-time collection, preserving a snapshot on failure, balanced busy state, injected clipboard.
- Native UI fixtures: populated laptop, desktop/unsupported readings, service/pressure warnings, failed refresh, both themes and compact layout. Screenshots capture only the disposable test host.
- Run the full core/app test suite, native UI tests, a release build, and package/signature validation. A read-only local collection smoke check verifies real source compatibility without opening the user's installed app.

## Source references

- [Apple: battery service conditions](https://support.apple.com/en-us/108376)
- [Apple: battery cycle counts and model-specific limits](https://support.apple.com/en-us/102888)
- [Apple: ProcessInfo and thermal/power state](https://developer.apple.com/documentation/foundation/processinfo)
- [Apple: IODisplayGetFloatParameter](https://developer.apple.com/documentation/iokit/1574900-iodisplaygetfloatparameter)
- The installed macOS SDK's public `IOPSKeys.h`, `IOPowerSources.h`, `IOGraphicsLib.h`, and `IOGraphicsTypes.h` define the public power/display APIs used by the collector.

## Delivery status

- [x] Feature scope, data rules, design direction, and verification plan saved.
- [x] System collector, conservative interpretation, and redacted report.
- [x] Native page, sidebar entry, loading/cancellation/refresh controls.
- [x] Isolated parser/model/UI tests and screenshot review.
- [x] Release bundle and documentation updated; `dist/Viper.app` is locally signed and its signature/property list are verified.

## Verification and current limits

- Eleven pure System tests and five isolated app-model tests pass. All sixteen native UI tests pass, including five System flows. The full SwiftPM suite passes 209 tests with three opt-in benchmarks skipped. See [TESTING.md](TESTING.md).
- Screenshots from the isolated host were reviewed for the Space laptop summary, processor/display details, startup storage/macOS, service/pressure warnings, failed refresh, and the minimum-width Website desktop. Previews are saved in `dist/System/` and contain sample data.
- A standalone read-only collection on this Apple M2 MacBook Air returned hardware, reported battery condition/maximum capacity/cycles, 16 GB physical memory, pressure, CPU/thermal, startup space/SMART, and SIP. One run completed in about 0.47 seconds; timing varies by Mac and this is not a whole-app benchmark.
- This Mac's driver did not expose brightness through the public interface. The percentage stays unavailable and Display settings remains the appropriate control. External monitors may require their own controls. CPU temperatures and fan speeds are also unavailable.
- Intel hardware is covered by parsing fixtures; a live Intel Mac and a full keyboard/VoiceOver audit remain manual coverage. Cycle counts never trigger a model-independent replacement threshold, and reported SMART/thermal readings cannot certify hardware health.
- The page is read-only: no brightness adjustment, battery setting change, privileged helper, macOS update check, continuous monitor, or telemetry retention is added.
