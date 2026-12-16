import Foundation
import XCTest

/// Exercises the complete review with a temporary app and a fixture Trash, never the user's apps.
final class UninstallerUITests: XCTestCase {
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
            attachment.name = "Uninstaller accessibility hierarchy"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        if app.state != .notRunning { app.terminate() }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.appendingPathComponent("support").path)
        try? FileManager.default.removeItem(at: root)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private var fixtureApp: URL { root.appendingPathComponent("Home/Applications/Fixture App.app") }
    private var fixtureData: URL { root.appendingPathComponent("Home/Library/Preferences/com.fixture.app.plist") }
    private var appRow: XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@", "uninstaller.app." + fixtureApp.path)).firstMatch
    }
    private var calls: [String] {
        ((try? String(contentsOf: root.appendingPathComponent("calls.txt"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func launch(_ scenario: String) {
        app.launchEnvironment["VIPER_UI_TEST_SCENARIO"] = scenario
        app.launch()
        let navigation = app.buttons["navigation.Uninstaller"]
        XCTAssertTrue(navigation.waitForExistence(timeout: 10))
        navigation.click()
        XCTAssertTrue(appRow.waitForExistence(timeout: 5))
    }

    private func text(_ string: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", string, string)).firstMatch
    }

    private func openReview() {
        appRow.click()
        XCTAssertTrue(app.buttons["uninstall.reviewConfirm"].waitForExistence(timeout: 5) || app.buttons["uninstall.enableChanges"].exists)
    }

    private func confirm() {
        app.buttons["uninstall.reviewConfirm"].click()
        let confirmation = app.sheets.buttons["Uninstall Fixture App"].firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        confirmation.click()
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows["main"].screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testAppRowHasOneActionAndReviewedRemovalCanBePutBack() {
        launch("uninstaller")
        XCTAssertFalse(app.buttons["Ignore Fixture App"].exists)
        XCTAssertFalse(app.buttons["Preview components of Fixture App"].exists)
        XCTAssertFalse(text("Show ignored apps").exists)
        screenshot("Uninstaller — one row action, fixture data")
        openReview()
        let selection = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Include com.fixture.app.plist")).firstMatch
        XCTAssertTrue(selection.waitForExistence(timeout: 3))
        selection.click()
        screenshot("Uninstaller — app and related file review")
        confirm()
        XCTAssertTrue(text("Fixture App is uninstalled.").waitForExistence(timeout: 5))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixtureApp.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixtureData.path))
        XCTAssertEqual(calls, ["uninstall:fixture-app"])
        app.buttons["Put everything back"].click()
        XCTAssertTrue(text("Put back 2 items.").waitForExistence(timeout: 5))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtureApp.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtureData.path))
    }

    func testReadOnlyCanBeEnabledInsideReviewWithoutStartingRemoval() {
        launch("uninstaller-read-only")
        openReview()
        XCTAssertTrue(text("Read-only mode is on.").exists)
        app.buttons["uninstall.enableChanges"].click()
        let enable = app.sheets.buttons["Enable reviewed changes"].firstMatch
        XCTAssertTrue(enable.waitForExistence(timeout: 3))
        enable.click()
        XCTAssertTrue(app.buttons["uninstall.reviewConfirm"].waitForExistence(timeout: 3))
        XCTAssertTrue(calls.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtureApp.path))
        confirm()
        XCTAssertTrue(text("Fixture App is uninstalled.").waitForExistence(timeout: 5))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtureData.path))
    }

    func testFailedToolInventoryStillOffersTheAppAndKeepsRelatedFiles() {
        launch("uninstaller-failed-tools")
        openReview()
        XCTAssertTrue(text("Related files are kept because").exists)
        confirm()
        XCTAssertTrue(text("Fixture App is uninstalled.").waitForExistence(timeout: 5))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixtureApp.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtureData.path))
    }

    func testJournalFailureIsVisibleInsideSheetAndKeepsApp() throws {
        launch("uninstaller")
        openReview()
        let support = root.appendingPathComponent("support")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: support.path)
        confirm()
        XCTAssertTrue(text("Viper couldn’t create its recovery journal").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["uninstall.reviewConfirm"].exists)
        XCTAssertTrue(calls.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtureApp.path))
        screenshot("Uninstaller — journal failure visible inside review")
    }

    func testCancelledTrashKeepsSelectedRelatedDataAndOffersRetry() {
        launch("uninstaller-cancelled")
        openReview()
        confirm()
        XCTAssertTrue(text("Nothing was removed.").waitForExistence(timeout: 5))
        XCTAssertTrue(text("Trash operation was cancelled").exists)
        XCTAssertTrue(app.buttons["Review again"].exists)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtureApp.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtureData.path))
    }
}
