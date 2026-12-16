import Foundation
import XCTest

/// Presentation regressions use a separate host, fake data, and fake permission resets.
final class CleanupSafetyUITests: XCTestCase {
    private var app: XCUIApplication!
    private var root: URL!
    private var suite = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        suite = "viper-ui-tests-" + UUID().uuidString
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("fixture-marker"))
        app = XCUIApplication()
        app.launchEnvironment = ["VIPER_UI_TEST_ROOT": root.path, "VIPER_UI_TEST_SUITE": suite]
    }

    override func tearDownWithError() throws {
        if (testRun?.totalFailureCount ?? 0) > 0, app.state != .notRunning {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Cleanup safety accessibility hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        if app.state != .notRunning { app.terminate() }
        try? FileManager.default.removeItem(at: root)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func launch(_ scenario: String, page: String = "Junk & Leftovers") {
        app.launchEnvironment["VIPER_UI_TEST_SCENARIO"] = scenario
        app.launch()
        let navigation = app.buttons["navigation." + page]
        XCTAssertTrue(navigation.waitForExistence(timeout: 10))
        navigation.click()
    }

    private func element(_ string: String) -> XCUIElement {
        let named = app.descendants(matching: .any).matching(identifier: string).firstMatch
        if named.exists { return named }
        return app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", string, string)).firstMatch
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows["main"].screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testEmptyCleanupKeepsCoverageAndKeptItemsVisible() {
        launch("cleanup-empty")
        XCTAssertTrue(element("The scan had limited access.").exists)
        XCTAssertTrue(element("Automatic selection is off.").exists)
        XCTAssertTrue(element("1 location could not be read.").exists)
        XCTAssertFalse(element("No junk found.").exists)
        element("Kept (1) — found, but not offered").click()
        XCTAssertTrue(element("Fixture app is running; this cache was kept.").exists)
        element("Scan coverage").click()
        XCTAssertTrue(element("Couldn’t read:").exists)
        screenshot("Cleanup — empty results retain coverage and kept items")
    }

    func testIncompleteOwnershipIsExplicitAndPreselectionHelpMatchesSetting() {
        launch("cleanup-preselect")
        XCTAssertTrue(element("Scans preselect confidently matched").exists)
        element("App leftovers").click()
        XCTAssertTrue(element("The scan had limited access.").exists)
        XCTAssertTrue(element("Possible leftovers were kept").exists)
        XCTAssertTrue(element("Scan coverage").exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Move '")).firstMatch.exists)
        screenshot("Cleanup — incomplete app ownership")
    }

    func testPrivacyControlsHaveContextualAccessibleNamesAndResetBusyState() throws {
        launch("privacy", page: "Privacy")
        let reset = app.buttons["Reset permissions for Fixture App"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Open Camera settings"].exists)
        XCTAssertTrue(app.buttons["Open Microphone settings"].exists)
        reset.click()
        let confirm = app.sheets.buttons["Reset permissions"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.click()
        XCTAssertTrue(element("Resetting permissions…").waitForExistence(timeout: 3))
        XCTAssertFalse(reset.isEnabled)
        try Data().write(to: root.appendingPathComponent("finish-reset"))
        XCTAssertTrue(element("Fixture App’s privacy permissions were reset.").waitForExistence(timeout: 5))
        let trace = (try? String(contentsOf: root.appendingPathComponent("calls.txt"), encoding: .utf8)) ?? ""
        XCTAssertEqual(trace.split(separator: "\n").map(String.init), ["permissions:com.fixture.app"])
    }
}
