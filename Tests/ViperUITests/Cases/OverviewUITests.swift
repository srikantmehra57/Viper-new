import Foundation
import XCTest

final class OverviewUITests: XCTestCase {
    private var app: XCUIApplication!
    private var root: URL!
    private var suite = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        root = FileManager.default.temporaryDirectory.appendingPathComponent("viper-overview-ui-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("fixture-marker"))
        suite = "viper-ui-tests-" + UUID().uuidString
        app = XCUIApplication()
        app.launchEnvironment = ["VIPER_UI_TEST_ROOT": root.path, "VIPER_UI_TEST_SUITE": suite]
    }

    override func tearDownWithError() throws {
        if (testRun?.totalFailureCount ?? 0) > 0, app.state != .notRunning {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Overview accessibility hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        if app.state != .notRunning { app.terminate() }
        try? FileManager.default.removeItem(at: root)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func launch(_ scenario: String, theme: String = "Space", compact: Bool = false) {
        app.launchEnvironment["VIPER_UI_TEST_SCENARIO"] = scenario
        app.launchEnvironment["VIPER_UI_TEST_THEME"] = theme
        app.launchEnvironment["VIPER_UI_TEST_COMPACT"] = compact ? "1" : "0"
        app.launch()
        XCTAssertTrue(app.buttons["overview.scanMac"].waitForExistence(timeout: 10))
    }

    private func text(_ string: String) -> XCUIElement {
        // macOS exposes SwiftUI header text with a different query role despite StaticText diagnostics.
        let named = app.descendants(matching: .any).matching(identifier: string).firstMatch
        if named.exists { return named }
        return app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", string, string)).firstMatch
    }

    private var calls: [String] {
        ((try? String(contentsOf: root.appendingPathComponent("calls.txt"), encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init)
    }

    private func wait(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed, file: file, line: line)
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows["main"].screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testCompactLiftStartsExactlyOneReadOnlyScan() {
        launch("quick-tools", compact: true)
        let button = app.buttons["overview.scanMac"]
        XCTAssertTrue(button.isHittable)
        let start = button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.58))
        start.click(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -24)))
        XCTAssertTrue(calls.isEmpty)
        start.click(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 88, dy: -76)))
        XCTAssertTrue(calls.isEmpty)
        start.click(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -74)))
        wait { self.app.buttons["smartCare.run"].exists }
        XCTAssertTrue(app.buttons["smartCare.run"].isHittable)
        XCTAssertEqual(calls.sorted(), ["check:all", "scan:junk", "scan:leftovers", "scan:storage", "system:read"])
        screenshot("Smart Care compact review")
    }

    func testKeyboardScanAndReviewNavigation() {
        launch("quick-tools-layout", compact: true)
        app.typeKey(",", modifierFlags: .command)
        let activity = app.buttons["Activity"]
        XCTAssertTrue(activity.waitForExistence(timeout: 5))
        activity.click()
        XCTAssertTrue(app.buttons["activity.copy"].waitForExistence(timeout: 5))
        XCTAssertTrue(calls.isEmpty)
        app.typeKey("m", modifierFlags: [.command, .shift])
        wait { self.app.buttons["smartCare.run"].exists }
        XCTAssertEqual(calls.filter { $0 == "check:all" }.count, 1)
        app.buttons["Scan details"].click()
        XCTAssertTrue(app.buttons["page.back"].waitForExistence(timeout: 5))
        screenshot("Scan details")
        app.typeKey("[", modifierFlags: .command)
        XCTAssertTrue(app.buttons["smartCare.run"].waitForExistence(timeout: 5))
        XCTAssertFalse(calls.contains { $0.hasPrefix("unexpected:") })
    }

    func testClickStartsScanAndSidebarOpensEachWorkspace() {
        launch("quick-tools-layout")
        screenshot("Smart Care")
        app.buttons["overview.scanMac"].click()
        wait { self.app.buttons["smartCare.run"].exists }
        XCTAssertEqual(calls.filter { $0 == "check:all" }.count, 1)
        for page in ["Junk & Leftovers", "Memory", "Storage", "Privacy", "System", "Uninstaller", "Updates", "Discover & Install", "Settings", "Overview"] {
            let link = app.buttons["navigation." + page]
            XCTAssertTrue(link.isHittable)
            link.click()
            XCTAssertTrue(link.isSelected)
            if ["Discover & Install", "Settings", "Uninstaller"].contains(page) { screenshot(page) }
        }
        XCTAssertFalse(calls.contains { $0.hasPrefix("unexpected:") })
    }

    func testPopulatedDashboardHasOneScanEntryAndReusesExistingUpdateReview() {
        launch("overview-rich")
        screenshot("Overview — populated Space theme")
        XCTAssertTrue(text("Inside your last scan").exists)
        XCTAssertTrue(text("2 app updates ready to review").exists)
        XCTAssertTrue(text("1 App Store catalog notice · availability unverified").exists)
        XCTAssertFalse(text("Tools").exists)
        XCTAssertTrue(text("Projects").exists)

        XCTAssertTrue(app.buttons["overview.scanMac"].isHittable)
        XCTAssertFalse(app.buttons["overview.checkUpdates"].exists)
        XCTAssertFalse(app.buttons["overview.scan"].exists)
        app.buttons["overview.reviewUpdates"].click()
        XCTAssertTrue(app.buttons["updates.check"].waitForExistence(timeout: 5))
        XCTAssertTrue(calls.isEmpty)
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
    }

    func testEmptyDashboardStartsOneMacScanAndScansOnlyItsFixture() {
        launch("overview-empty")
        XCTAssertTrue(text("Capacity unavailable").exists)
        XCTAssertTrue(text("No scan yet").exists)
        XCTAssertTrue(text("Apps haven't been checked").exists)
        XCTAssertFalse(text("No confirmed updates").exists)
        screenshot("Overview — empty state")

        app.buttons["overview.scanMac"].click()
        XCTAssertTrue(text("All five checks finished.").waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["scan.retry.storage"].exists)
        app.buttons["scan.review.storage"].click()
        XCTAssertTrue(app.buttons["navigation.Storage"].isSelected)
        app.buttons["navigation.Overview"].click()
        XCTAssertTrue(app.staticTexts["overview.scan.total"].waitForExistence(timeout: 10))
        XCTAssertTrue(text("2 files").exists)
        XCTAssertTrue(text("Your Mac, at a glance.").exists)
        XCTAssertTrue(calls.contains("check:all"))
        XCTAssertTrue(calls.contains("system:read"))
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") || $0.hasPrefix("uninstall:") })
    }

    func testSavedUpdateResultIsNotPresentedAsAvailableToday() {
        launch("overview-stale", theme: "Website", compact: true)
        XCTAssertLessThanOrEqual(app.windows["main"].frame.width, 961)
        XCTAssertTrue(app.buttons["overview.scanMac"].isHittable)
        screenshot("Overview — compact Website theme")
        app.activate()
        app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 450)
        XCTAssertTrue(text("2 at the last app check").exists)
        XCTAssertFalse(app.buttons["overview.reviewUpdates"].exists)
        XCTAssertFalse(text("2 app updates ready to review").exists)
        screenshot("Overview — compact saved result")
        app.buttons["navigation.Updates"].click()
        XCTAssertTrue(text("2 updates at the last check.").waitForExistence(timeout: 5))
        XCTAssertTrue(text("Check again to confirm what’s available").exists)
        XCTAssertFalse(app.buttons["updates.all"].firstMatch.isEnabled)
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
    }

    func testLimitedScanAndGrowingFoldersRemainClear() {
        launch("overview-limited")
        XCTAssertTrue(text("Partial scan").exists)
        XCTAssertTrue(text("Storage is getting tight").exists)
        app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: 450)
        let growing = app.descendants(matching: .any).matching(identifier: "Growing").firstMatch
        XCTAssertTrue(growing.waitForExistence(timeout: 5))
        growing.click()
        XCTAssertTrue(text("Folders gaining space").exists)
        XCTAssertTrue(text("One scan had limited coverage; this comparison may be incomplete.").exists)
        screenshot("Overview — growth and activity")
    }
}
