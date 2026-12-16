# Uninstaller and overlapping actions — 10 October 2026

The uninstall flow now uses one app-row action and one review. Ignore and the separate Components preview are removed. Overview has one Scan my Mac action; focused tools retain their own checks. Existing working-tree upgrades were preserved.

## Findings and fixes

| Priority | Trigger and problem | Result |
| --- | --- | --- |
| P1 | App review could fail while waiting for an unrelated tool inventory, or when app inventory was unreadable. | Review uses injected app inventory and already-loaded tools. Incomplete ownership offers the required app/package with an explanation and keeps related files. |
| P1 | Application Trash used the same synchronous filesystem operation as ordinary user files. | App bundles now use `NSWorkspace.recycle`; cancellation, failure, or an unverifiable result keeps related data. The returned Trash location supports Put back. Administrator authorization itself remains a manual check. |
| P1 | Read-only and journal failures could produce a disabled action or an alert behind the review sheet. | The reason and failure appear inside the sheet. Enabling reviewed changes requires a separate uninstall confirmation. Failed reviews/removals offer a fresh review. |
| P1 | Tool refresh ran while the uninstall lock was still held, so the tool list could remain empty. | The lock ends before refreshing inventories. Removal and planning settle before quitting; late cancelled reviews cannot overwrite a closed sheet. |
| P1 | “Preselect rebuildable items” also selected exact preferences and app data. | Personal settings/data require selection. Exact caches/logs without warnings can be preselected; junk cleanup retains its exact developer-cache and old-temporary-file defaults. |
| P1 | A failed outcome write for an app-only transaction could later be marked complete. | A failed or incomplete recording prevents completion and remains available as interrupted work. Errors remain visible and recorded Trash paths can still be restored. |
| P2 | Ignore, Components, and clicking the row exposed competing flows. Duplicate app copies lacked visible paths. | One full-width row opens the review with its components. App paths distinguish copies; legacy ignore settings no longer hide apps. |
| P2 | Overview offered Check apps, Scan storage, and Scan my Mac together; completed checks still had Retry. | Overview opens the combined check. Retry appears only for failed/cancelled checks; result links wrap at narrower widths. The unchecked-app hint names the current action. |

The app-folder boundary also compares canonical parent/home paths, so macOS path aliases do not reject a valid reviewed app. Existing identity, shared-owner, protected-app, and package-manager checks remain in place.

Apple describes `NSWorkspace.recycle` as a Finder-style Trash operation with a result-location mapping and possible Finder UI. This supports the API choice; it does not prove password authorization on this Mac. [Apple API documentation](https://developer.apple.com/documentation/appkit/nsworkspace/recycle(_:completionhandler:)).

## Captured flow

Before screenshots are from the running production app during this audit. Overview, inventory, and Bear review were captured again after opening the rebuilt release. Both Bear reviews were cancelled without removal. The selection/error examples come from the isolated native UI-test host, using temporary Fixture App data. Every screenshot below was saved and visually inspected in this run.

1. **Overview — simplified and verified.** The capacity, saved-result timestamp, and coverage labels remain useful. Three overlapping primary actions became one. Native tests cover both themes, the empty state, existing-result navigation, and the minimum window width. Small secondary text and complete VoiceOver reading order still need a manual audit.

   Before:

   ![Overview before: three overlapping scan actions](/Users/shri/Downloads/Projects/Viper/docs/audits/2026-10-10/01-overview-before.png)

   After:

   ![Rebuilt Overview: one Scan my Mac action](/Users/shri/Downloads/Projects/Viper/docs/audits/2026-10-10/08-overview-release.png)

2. **Uninstaller inventory — simplified and verified.** Source/use facts and filters remain available. Each app has one review action and a visible path. The button's accessibility label includes the app, version, path, and purpose. Native tests verify the legacy ignore setting cannot hide the fixture. Whole-list Tab/Space navigation was not audited.

   Before:

   ![Uninstaller before: Ignore and Components compete with the app row](/Users/shri/Downloads/Projects/Viper/docs/audits/2026-10-10/02-uninstaller-before.png)

   After:

   ![Rebuilt Uninstaller: one row action and visible paths distinguish duplicate ChatGPT copies](/Users/shri/Downloads/Projects/Viper/docs/audits/2026-10-10/09-uninstaller-release.png)

3. **Review, removal, and recovery — verified with fixtures.** The required app is clearly marked; related preferences/data need a choice. The primary action names uninstall and leads to confirmation. Read-only mode, missing tool inventory, cancellation, journal failure, removal, and Put back are covered by native tests. The error appears in the review itself. Screenshots show the review/error states; execution and restoration are verified by fixture filesystem assertions. Live administrator prompts and real package removals were not exercised.

   Before:

   ![Original Bear review with system-owned wording and Move items to Trash action](/Users/shri/Downloads/Projects/Viper/docs/audits/2026-10-10/03-uninstall-review-before.png)

   Rebuilt Bear review, cancelled without removal:

   ![Rebuilt Bear review with optional data unselected and one Uninstall action](/Users/shri/Downloads/Projects/Viper/docs/audits/2026-10-10/10-uninstall-review-release.png)

   After explicit selection of fixture preferences in the isolated test host:

   ![Uninstall review with required app and explicitly selected preferences](/Users/shri/Downloads/Projects/Viper/docs/audits/2026-10-10/05-uninstall-review-after.png)

   Journal-error state:

   ![Journal error visible inside the uninstall review; fixture app is kept](/Users/shri/Downloads/Projects/Viper/docs/audits/2026-10-10/06-journal-error-after.png)

## Validation and delivery

- Swift tests: **284 executed; 281 passed, 3 opt-in benchmarks skipped, zero failures** (239 core / 45 app-model tests). Log: `.build/final-fixes-test.log`.
- Full native UI suite: **24 passed, zero failures**. Result bundle: `.build/ui-tests/UninstallerFinalRun.xcresult`; log: `.build/ui-fixes-final.log`.
- Release build passed. Log: `.build/fixes-release-build.log`.
- Release app packaged at [dist/Viper.app](/Users/shri/Downloads/Projects/Viper/dist/Viper.app). `codesign --verify --deep --strict`, bundle property-list validation, and `git diff --check` passed. The bundle has a local ad-hoc signature. Log: `.build/fixes-package.log`.
- Opened the packaged release and verified the single Overview action, simplified inventory, visible duplicate-copy paths, and Bear review. Left the rebuilt app open on Uninstaller after cancelling the review. The installed `/Applications/Viper.app` copy was not replaced; use the workspace bundle above for these fixes.
- Tests use isolated `AppEnvironment` dependencies, temporary app/data/Trash directories, unique defaults suites, and fake package managers. They do not uninstall a user's app or invoke a real package manager.

Detailed coverage and reproduction commands are in [TESTING.md](/Users/shri/Downloads/Projects/Viper/docs/TESTING.md).
