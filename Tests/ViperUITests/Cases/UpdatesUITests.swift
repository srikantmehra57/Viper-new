import XCTest

/// Uses a separate app bundle compiled with VIPER_UI_TESTING and fake AppEnvironment operations.
/// Fixture files/defaults belong to this test only; the user's installed Viper is never launched or stopped.
final class UpdatesUITests: XCTestCase {
    private var app: XCUIApplication!
    private var root: URL!
    private var suite: String!

    override func setUpWithError() throws {
        continueAfterFailure = false
        suite = "viper-ui-tests-\(UUID().uuidString)"
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("support"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("caches"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("fixture-marker"))
        app = XCUIApplication()
        app.launchEnvironment = ["VIPER_UI_TEST_ROOT": root.path, "VIPER_UI_TEST_SUITE": suite]
    }

    override func tearDownWithError() throws {
        if (testRun?.totalFailureCount ?? 0) > 0, app.state != .notRunning {
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "Test host accessibility hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            let trace = XCTAttachment(string: calls.joined(separator: "\n"))
            trace.name = "Fake provider calls"
            trace.lifetime = .keepAlways
            add(trace)
        }
        if app.state != .notRunning { app.terminate() }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.appendingPathComponent("support").path)
        try? FileManager.default.removeItem(at: root)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func launch(_ scenario: String = "updates") {
        app.launchEnvironment["VIPER_UI_TEST_SCENARIO"] = scenario
        app.launch()
        XCTAssertTrue(app.buttons["navigation.Updates"].waitForExistence(timeout: 10))
    }

    private func check() {
        app.buttons["navigation.Updates"].click()
        let button = app.buttons["updates.check"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        button.click()
    }

    private var calls: [String] {
        ((try? String(contentsOf: root.appendingPathComponent("calls.txt"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func wait(_ condition: @escaping () -> Bool, timeout: TimeInterval = 8, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: timeout), .completed, file: file, line: line)
    }

    private var all: XCUIElement { app.buttons["updates.all"].firstMatch }

    func testUpdateAllReviewsThenRunsOnlyEligiblePackages() {
        launch()
        check()
        wait { self.all.isEnabled }
        XCTAssertEqual(all.label, "Update all (2)")
        all.click()
        XCTAssertTrue(app.buttons["updateReview.confirm"].waitForExistence(timeout: 5))
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
        app.buttons["updateReview.confirm"].click()
        wait { self.calls.filter { $0.hasPrefix("upgrade:") }.count == 2 }
        XCTAssertEqual(calls.filter { $0.hasPrefix("upgrade:") }, ["upgrade:alpha", "upgrade:beta"])
        wait { !self.all.isEnabled }
    }

    func testSelectedUpdateAndReviewKeyboardShortcuts() {
        launch()
        check()
        wait { self.all.isEnabled }
        let checkbox = app.checkBoxes["updates.select.alpha"]
        XCTAssertTrue(checkbox.exists)
        XCTAssertEqual(checkbox.label, "Select Alpha")
        checkbox.click()
        XCTAssertTrue(app.buttons["updates.selected"].waitForExistence(timeout: 3))
        checkbox.click()
        wait { !self.app.buttons["updates.selected"].exists }
        checkbox.click()
        XCTAssertTrue(app.buttons["updates.selected"].waitForExistence(timeout: 3))
        app.buttons["updates.selected"].click()
        XCTAssertTrue(app.buttons["updateReview.confirm"].waitForExistence(timeout: 5))
        app.windows["main"].typeKey(XCUIKeyboardKey.escape.rawValue, modifierFlags: [])
        wait { !self.app.buttons["updateReview.confirm"].exists }
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
        app.buttons["updates.selected"].click()
        XCTAssertTrue(app.buttons["updateReview.confirm"].waitForExistence(timeout: 5))
        app.windows["main"].typeKey(XCUIKeyboardKey.return.rawValue, modifierFlags: [])
        wait { self.calls.contains("upgrade:alpha") }
        XCTAssertFalse(calls.contains("upgrade:beta"))
        app.windows["main"].typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Update sources"].waitForExistence(timeout: 5))
    }

    func testOfflineRetryPreservesSuccessfulResults() {
        launch("offline")
        check()
        let retry = app.buttons["updates.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        XCTAssertEqual(all.label, "Update all (1)")
        retry.click()
        wait { self.all.label == "Update all (2)" && self.all.isEnabled }
        XCTAssertEqual(calls.filter { $0.hasPrefix("check:") }, ["check:all", "check:retry:npm"])
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
    }

    func testCancelledCheckKeepsPartialResults() {
        launch("slow-check")
        check()
        XCTAssertTrue(app.staticTexts["Alpha"].waitForExistence(timeout: 5))
        XCTAssertFalse(all.isEnabled)
        app.buttons["updates.cancelCheck"].click()
        XCTAssertTrue(app.buttons["updates.check"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Alpha"].exists)
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
    }

    func testUnwritableJournalNeverRunsAnUpdate() throws {
        launch()
        check()
        wait { self.all.isEnabled }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.appendingPathComponent("support").path)
        all.click()
        XCTAssertTrue(app.buttons["updateReview.confirm"].waitForExistence(timeout: 5))
        app.buttons["updateReview.confirm"].click()
        XCTAssertTrue(app.sheets.staticTexts.matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@",
            "couldn’t create its recovery journal", "couldn’t create its recovery journal")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
    }

    func testInterruptedRunIsVerifiedAndDismissalSurvivesRelaunch() {
        launch("recovery")
        let ok = app.sheets.buttons["OK"]
        if ok.waitForExistence(timeout: 5) { ok.click() }
        XCTAssertTrue(app.staticTexts["Not completed (currently 1.0)"].waitForExistence(timeout: 8))
        XCTAssertEqual(calls.filter { $0.hasPrefix("verify:") }, ["verify:alpha"])
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
        app.buttons["Dismiss"].click()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["navigation.Updates"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Dismiss"].exists)
        XCTAssertFalse(app.staticTexts["Interrupted package work"].exists)
    }

    func testReadOnlyRequiresEnablingThenSeparateReview() {
        launch("read-only")
        check()
        wait { self.all.isEnabled }
        all.click()
        let enable = app.sheets.buttons["Turn on reviewed changes"]
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["updateReview.confirm"].exists)
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
        app.sheets.buttons["Cancel"].click()
        wait { !enable.exists }
        all.click()
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        enable.click()
        XCTAssertTrue(app.buttons["updateReview.confirm"].waitForExistence(timeout: 5))
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
        app.buttons["updateReview.confirm"].click()
        wait { self.calls.filter { $0.hasPrefix("upgrade:") }.count == 2 }
    }
}
