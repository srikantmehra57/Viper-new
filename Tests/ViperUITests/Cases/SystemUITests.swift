import Foundation
import XCTest

final class SystemUITests: XCTestCase {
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
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "System test accessibility hierarchy"; hierarchy.lifetime = .keepAlways; add(hierarchy)
        }
        if app.state != .notRunning { app.terminate() }
        try? FileManager.default.removeItem(at: root)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }
    private func launch(_ scenario: String, compact: Bool = false, theme: String = "Space", waitForSnapshot: Bool = true) {
        app.launchEnvironment["VIPER_UI_TEST_SCENARIO"] = scenario
        app.launchEnvironment["VIPER_UI_TEST_COMPACT"] = compact ? "1" : "0"
        app.launchEnvironment["VIPER_UI_TEST_THEME"] = theme
        app.launch()
        XCTAssertTrue(app.buttons["navigation.System"].waitForExistence(timeout: 10))
        XCTAssertTrue(calls.isEmpty, "No system read should run before opening System")
        app.activate()
        app.buttons["navigation.System"].click()
        if waitForSnapshot { XCTAssertTrue(element("system.model").waitForExistence(timeout: 10)) }
    }
    private func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: identifier).firstMatch }
    private func text(_ string: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", string, string)).firstMatch
    }
    private var calls: [String] {
        ((try? String(contentsOf: root.appendingPathComponent("calls.txt"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }
    private func wait(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed, file: file, line: line)
    }
    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.windows["main"].screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }
    private func visible(_ target: XCUIElement) -> Bool {
        guard target.exists, !target.frame.isEmpty else { return false }
        return app.windows["main"].frame.insetBy(dx: 5, dy: 35).contains(target.frame)
    }

    /// Scrolls in small steps so the check does not depend on exact panel heights.
    private func scroll(until condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<12 where !condition() { app.scrollViews.firstMatch.scroll(byDeltaX: 0, deltaY: -150) }
        wait(condition, file: file, line: line)
    }

    func testLaptopSeparatesBatteryHealthAndChargeAndCopiesOnlyItsFixtureReport() {
        launch("system-laptop")
        screenshot("System — laptop Space theme")
        XCTAssertEqual(element("system.battery.capacity").value as? String, "91%")
        XCTAssertEqual(element("system.battery.charge").value as? String, "67%")
        XCTAssertEqual(element("system.memory.pressure").value as? String, "Normal")
        XCTAssertTrue(text("Readings look steady").exists)
        app.activate()
        app.buttons["system.copy"].click()
        wait { FileManager.default.fileExists(atPath: self.root.appendingPathComponent("copied-report.txt").path) }
        let report = (try? String(contentsOf: root.appendingPathComponent("copied-report.txt"), encoding: .utf8)) ?? ""
        XCTAssertTrue(report.contains("Maximum capacity: 91%"))
        XCTAssertTrue(report.contains("Charge now: 67%"))
        XCTAssertTrue(report.contains("Brightness: 64%"))
        XCTAssertFalse(report.contains("PRIVATE-SERIAL"))
        app.buttons["system.refresh"].click()
        wait { self.calls.filter { $0 == "system:read" }.count == 2 && self.app.buttons["system.refresh"].exists }
        app.activate()
        scroll { self.visible(self.element("system.display.brightness.0")) && self.visible(self.element("system.display.brightness.1")) }
        XCTAssertTrue(text("Brightness: 64%").exists)
        XCTAssertTrue(text("Brightness: Unavailable").exists)
        XCTAssertTrue(visible(element("system.storage.smart")))
        screenshot("System — display and startup drive details")
        scroll { self.visible(self.element("system.software.uptime")) }
        screenshot("System — macOS details")
    }

    func testDesktopDoesNotShowFakeBatteryOrHealthyUnknownReadings() {
        launch("system-desktop", compact: true, theme: "Website")
        screenshot("System — compact desktop Website theme")
        XCTAssertLessThanOrEqual(app.windows["main"].frame.width, 961)
        XCTAssertEqual(element("system.battery.capacity").value as? String, "No battery")
        XCTAssertEqual(element("system.memory.pressure").value as? String, "Unavailable")
        XCTAssertTrue(text("Health readings unavailable").exists)
        XCTAssertTrue(text("No internal battery").exists)
        XCTAssertFalse(text("Readings look steady").exists)
        XCTAssertFalse(text("0% charge").exists)
    }

    func testMeasuredWarningsAreVisibleWithoutChangingAnything() {
        launch("system-warnings")
        screenshot("System — measured health warnings")
        for id in ["thermal", "memory", "battery-health", "storage"] { XCTAssertTrue(element("system.concern." + id).exists) }
        XCTAssertTrue(text("4 things to review").exists)
        XCTAssertEqual(calls, ["system:read"])
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
    }

    func testFailedRefreshKeepsThePreviousSnapshotVisible() {
        launch("system-failed-refresh")
        app.activate()
        app.buttons["system.refresh"].click()
        XCTAssertTrue(text("The refresh couldn't finish. The previous reading is still shown.").waitForExistence(timeout: 8))
        XCTAssertTrue(element("system.model").exists)
        XCTAssertEqual(element("system.battery.capacity").value as? String, "91%")
        XCTAssertTrue(app.buttons["system.copy"].isEnabled)
        screenshot("System — previous snapshot after failed refresh")
    }

    func testCancellationAndLeavingThePageUnwindTheReader() {
        launch("system-slow", waitForSnapshot: false)
        XCTAssertTrue(app.buttons["system.cancel"].waitForExistence(timeout: 5))
        wait { self.calls.contains("system:read") }
        app.activate()
        app.buttons["system.cancel"].click()
        XCTAssertTrue(app.buttons["system.refresh"].waitForExistence(timeout: 5))
        XCTAssertTrue(text("Reading cancelled.").exists)
        app.buttons["system.refresh"].click()
        wait { self.calls.filter { $0 == "system:read" }.count == 2 }
        app.buttons["navigation.Overview"].click()
        XCTAssertTrue(app.buttons["overview.scanMac"].waitForExistence(timeout: 5))
        app.buttons["navigation.System"].click()
        wait { self.calls.filter { $0 == "system:read" }.count == 3 }
        app.buttons["system.cancel"].click()
        XCTAssertTrue(app.buttons["system.refresh"].waitForExistence(timeout: 5))
    }
}
