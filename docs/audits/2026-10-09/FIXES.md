# Audit fixes — 9 October 2026

The five defects in [the original audit](REPORT.md) are corrected in the working tree. Existing unrelated changes were preserved. The [feature roadmap](../../FEATURE_ROADMAP.md) contains proposed additions and functionality improvements; those proposals are not implemented by this patch.

## Corrections

| Finding | Result | Regression evidence |
| --- | --- | --- |
| Storage cleanup accepted same-size replacement files | Storage scans retain identity, timestamps and byte size from their existing `lstat`. Cleanup rejects missing or changed scan identity and mismatched allocation; it checks again after fingerprinting and asynchronous ownership validation. | Real scanner fixtures cover same-size replacement, in-place edits, missing identity, valid removal, and replacement during the ownership check. |
| Leftovers remained eligible with incomplete app inventory | An incomplete scan retains possible leftovers and exposes unavailable application folders. Execution retains an item if inventory throws or reports unavailable folders; running-app, Launch Services and exact shared-group ownership checks remain required. | Core tests cover ordinary/shared candidates and returning owners; isolated AppModel tests cover partial scan coverage, failed/partial execution checks and a successful fixture-only cleanup. |
| Permission resets bypassed operation coordination | `.permissionReset` participates in the mutation lock. Duplicate/conflicting requests are rejected, safety and running state are checked again before execution, and quit waits for completion. Busy state and result messages are visible. | Coordinator/model tests cover mutual exclusion, duplicate submission, read-only mode, last-moment safety changes, failure cleanup and quit settlement. The UI test uses a fake reset and verifies disabled controls and a result. |
| Empty cleanup hid coverage and kept items | Coverage, unreadable locations and kept reasons render for zero candidates. Partial scans explicitly say access was limited; complete empty scans say nothing is eligible. | Native UI tests expand both disclosures with zero candidates and check incomplete-ownership messaging. |
| Selection help contradicted settings | Help text follows the preselection setting and keeps user review explicit. | UI tests cover both settings; a model test confirms no automatic selection by default. |

Additional walkthrough improvements: the Updates empty state now shows saved count/date, prior failures and separate unverified App Store notices; it requires a new check before selecting updates. Privacy buttons identify the app or permission category in their accessible names. Kept-item Finder actions name their target.

`AppEnvironment` now injects cleanup directories, app ownership/running state, Trash operations and permission resets. The regression suite never calls real package managers or `tccutil`, and cleanup mutations use disposable fixture folders only.

## Validation

- `swift test`: **222 passed, 3 opt-in benchmarks skipped, zero failures** (200 core tests including skips, 25 app tests). Thirteen core/model regression tests were added.
- `bash scripts/test-ui.sh -resultBundlePath .build/ui-tests/AuditFixes.xcresult`: **19 native UI tests passed**, including three new cleanup/privacy cases and an extended saved-update case. All existing update/recovery, Overview and System cases passed.
- Screenshot inspection caught an unavailable warning symbol; it was replaced with `exclamationmark.triangle`. Both affected cleanup UI tests passed again in `.build/ui-tests/AuditFixesVisual.xcresult`, and the final screenshot confirms the warning renders.
- `swift build -c release`: passed after the final icon correction. `bash scripts/build-app.sh release --skip-build` rebuilt `dist/Viper.app`; strict signature verification and `plutil -lint` passed. The app has a local ad-hoc signature and was not notarized or substituted for a running app.
- The original audit reproduction was compiled against the updated core. [After-fix output](reproduction-after-fixes.txt) reports `Stale scan still accepted: false`, zero offered leftovers under incomplete inventory, and no default-selectable candidates. [Before-fix output](reproduction-output.txt) is retained for comparison.

Saved logs: [core and model tests](fix-swift-test.log), [full native UI suite](fix-ui-tests.log), [final cleanup UI checks](fix-ui-visual.log), [release build](fix-release-build.log).

Final captures use fixture data in the separate UI-test host:

![Empty cleanup retains warnings, kept items and expanded coverage](05-cleanup-empty-fixed.png)

![Incomplete app inventory keeps possible leftovers](06-leftovers-incomplete-fixed.png)

The first test run exposed a fixture assertion comparing `/var` with its canonical `/private/var` alias; that assertion now compares canonical paths. The first UI run found an ambiguous query matching both a Touch Bar button and the native confirmation sheet; the query now targets the sheet. Neither failure required changing production behavior.

## Boundaries

File revalidation is an optimistic filesystem check, not an atomic transaction against arbitrary concurrent external writes. The existing path/symlink, identity and fingerprint protections remain in place. Ownership can only be established from accessible inventories and known mounted applications; Viper now retains candidates whenever reported inventory coverage is incomplete.

Native accessibility assertions validate labels and behavior; a complete manual VoiceOver/keyboard audit remains on the roadmap. Real permission changes, package mutations and crash recovery should still be exercised on a disposable Mac before distribution. The local development signature is separate from Developer ID signing/notarization.
