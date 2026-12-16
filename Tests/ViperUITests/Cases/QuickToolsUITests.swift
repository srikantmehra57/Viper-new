import Foundation
import XCTest

/// Palette behavior against the isolated fixture host: navigation, pinning, keyboard contract,
/// and proof that read-only dispatches reach only their faked providers.
final class QuickToolsUITests: XCTestCase {
    private var app: XCUIApplication!
    private var root: URL!
    private var suite = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        root = FileManager.default.temporaryDirectory.appendingPathComponent("viper-quicktools-ui-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("fixture-marker"))
        suite = "viper-ui-tests-" + UUID().uuidString
        app = XCUIApplication()
        app.launchEnvironment = ["VIPER_UI_TEST_ROOT": root.path, "VIPER_UI_TEST_SUITE": suite]
    }

    override func tearDownWithError() throws {
        if (testRun?.totalFailureCount ?? 0) > 0, app.state != .notRunning {
            let attachment = XCTAttachment(string: app.debugDescription)
            attachment.name = "Quick tools accessibility hierarchy"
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

    private var search: XCUIElement { app.textFields["quickTools.search"] }

    private func openPalette() {
        app.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(search.waitForExistence(timeout: 5))
    }

    private func searchFor(_ query: String) {
        if !search.exists { openPalette() }
        search.click()
        app.typeText(query)
    }

    func testCommandKOpensSearchesAndNavigatesWithoutAnyChecks() {
        launch("quick-tools")
        openPalette()
        // The palette must put the caret in search itself; typing without clicking proves it.
        app.typeText("Open Storage")
        XCTAssertEqual(search.value as? String, "Open Storage")
        XCTAssertTrue(app.buttons["quickTools.row.open.storage"].waitForExistence(timeout: 5))
        app.typeKey(.return, modifierFlags: [])
        wait { self.app.buttons["navigation.Storage"].isSelected }
        XCTAssertFalse(search.exists)
        // Typing a navigation word opened the page only — no provider was contacted.
        XCTAssertTrue(calls.isEmpty)

        openPalette()
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(search.waitForExistence(timeout: 1))
        XCTAssertTrue(app.buttons["navigation.Storage"].isSelected)
        XCTAssertTrue(calls.isEmpty)
    }

    func testArrowsPickBetweenOpeningUpdatesAndChecking() {
        launch("quick-tools")
        searchFor("updates")
        // First match opens the page; no check runs.
        app.typeKey(.return, modifierFlags: [])
        wait { self.app.buttons["navigation.Updates"].isSelected }
        XCTAssertFalse(calls.contains("check:all"))

        openPalette()
        searchFor("updates")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.return, modifierFlags: [])
        wait { self.calls.contains("check:all") }
        // The check itself ran the fake; applying anything still waits for the review sheet.
        XCTAssertTrue(app.buttons["updates.all"].waitForExistence(timeout: 10))
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
    }

    func testTabChainSpaceAndPinToggleStayInsideThePalette() {
        launch("quick-tools")
        searchFor("scan leftovers")
        XCTAssertTrue(app.buttons["quickTools.row.scan.leftovers"].waitForExistence(timeout: 5))
        // search -> run -> pin -> Close -> search: two Tabs land on the selected row's pin.
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.tab, modifierFlags: [.shift])
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.tab, modifierFlags: [])
        screenshot("Quick tools — focused pin")
        app.typeKey(.space, modifierFlags: [])
        // Space pressed the pin, not the row: palette stays, pin becomes "Unpin".
        XCTAssertTrue(search.exists)
        XCTAssertTrue(app.buttons["quickTools.pin.scan.leftovers"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["quickTools.pin.scan.leftovers"].label.contains("Unpin"))
        XCTAssertFalse(calls.contains("scan:leftovers"))
        // Shift-Tab steps back to the run button; Space would execute — press Tab past it instead.
        app.typeKey(.tab, modifierFlags: [.shift])
        // A literal space typed in search is a space, not a key press.
        search.click()
        app.typeText(" ")
        XCTAssertTrue((search.value as? String)?.contains(" ") ?? false)
        // ⌘⇧P toggles the pin off again without executing anything.
        app.typeKey("p", modifierFlags: [.command, .shift])
        wait { self.app.buttons["quickTools.pin.scan.leftovers"].label.contains("Pin") && !self.app.buttons["quickTools.pin.scan.leftovers"].label.contains("Unpin") }
        XCTAssertTrue(search.exists)
        XCTAssertTrue(calls.isEmpty)
    }

    func testPinnedFavoriteSurvivesRelaunchAndDispatchesSafely() {
        launch("quick-tools")
        openPalette()
        searchFor("Open Updates")
        app.typeKey("p", modifierFlags: [.command, .shift])
        wait { self.app.buttons["quickTools.pin.open.updates"].label.contains("Unpin") }
        screenshot("Quick tools — pinned row (Space theme)")
        app.typeKey(.escape, modifierFlags: [])

        // Same fixture and suite: the pin is in defaults, so the menu appears after relaunch.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["overview.scanMac"].waitForExistence(timeout: 10))
        let favorites = app.descendants(matching: .any).matching(identifier: "quickTools.favorites").firstMatch
        XCTAssertTrue(favorites.waitForExistence(timeout: 5))
        favorites.click()
        let item = app.menuItems["Open Updates"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        // The native menu popup is a separate window; the capture shows the affordance.
        screenshot("Quick tools — favorites menu open")
        item.click()
        wait { self.app.buttons["navigation.Updates"].isSelected }
        XCTAssertTrue(calls.isEmpty)

        // Removing the only pin removes the menu.
        openPalette()
        searchFor("Open Updates")
        app.buttons["quickTools.pin.open.updates"].click()
        wait { !self.app.buttons["quickTools.pin.open.updates"].label.contains("Unpin") }
        app.typeKey(.escape, modifierFlags: [])
        wait { !self.app.descendants(matching: .any).matching(identifier: "quickTools.favorites").firstMatch.exists }
    }

    func testEmptyResultsAndUnavailableReasonsDoNoWork() {
        launch("quick-tools")
        searchFor("zzzqqq")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "quickTools.empty").firstMatch.waitForExistence(timeout: 5))
        screenshot("Quick tools — empty state")
        app.typeKey(.return, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: [])
        XCTAssertTrue(search.exists)
        XCTAssertTrue(calls.isEmpty)
        app.typeKey(.escape, modifierFlags: [])

        // Unavailable actions explain themselves and can't run.
        app.terminate()
        app.launchEnvironment["VIPER_UI_TEST_SCENARIO"] = "quick-tools-slow-check"
        app.launch()
        XCTAssertTrue(app.buttons["overview.scanMac"].waitForExistence(timeout: 10))
        searchFor("contacts")
        app.typeKey(.return, modifierFlags: [])
        wait { self.calls.contains("check:all") }
        openPalette()
        searchFor("contacts")
        let row = app.buttons["quickTools.row.check.updates"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(row.isEnabled)
        XCTAssertTrue(text("Wait for the update check to finish first.").exists)
        screenshot("Quick tools — disabled with reason")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertEqual(calls.filter { $0 == "check:all" }.count, 1)
        XCTAssertTrue(search.exists)
        app.typeKey(.escape, modifierFlags: [])
        wait { !self.search.exists }
        // The running check can still be cancelled from its page.
        app.buttons["updates.cancelCheck"].click()
        wait { !self.calls.isEmpty && self.app.buttons["updates.check"].exists }
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
    }

    // Multiple matches focus each control per-row: Tab reaches Open Updates' run button,
    // Down carries that focus to the same control on Check for updates, Space runs exactly it.
    func testFocusCarriesAcrossMultipleMatches() {
        launch("quick-tools")
        searchFor("updates")
        XCTAssertTrue(app.buttons["quickTools.row.open.updates"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["quickTools.row.check.updates"].exists)
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        wait { !self.search.exists }
        wait { self.calls.contains("check:all") }
        XCTAssertEqual(calls.filter { $0 == "check:all" }.count, 1)
        XCTAssertFalse(calls.contains { $0.hasPrefix("unexpected:") })
        // Nothing was pinned either.
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "quickTools.favorites").firstMatch.exists)
    }

    // With several matches, Shift-Tab walks the same chain backwards to search, which keeps typing.
    func testShiftTabAcrossMultipleRowsReturnsToSearch() {
        launch("quick-tools")
        searchFor("scan")
        XCTAssertTrue(app.buttons["quickTools.row.open.storage"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["quickTools.row.scan.mac"].exists)
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.tab, modifierFlags: [.shift])
        app.typeKey(.tab, modifierFlags: [.shift])
        // Keyboard refocus selects the field's text; typing replaces it and keeps working.
        app.typeText("junk")
        XCTAssertEqual(search.value as? String, "junk")
        XCTAssertTrue(app.buttons["quickTools.row.open.junk"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["quickTools.row.open.junk"].isSelected)
    }

    // Clicking the pin on a non-selected row reorders the results but keeps the selection.
    func testPinningAnotherRowKeepsSelection() {
        launch("quick-tools")
        openPalette()
        XCTAssertTrue(app.buttons["quickTools.row.open.overview"].isSelected)
        app.buttons["quickTools.pin.open.system"].click()
        wait { self.app.buttons["quickTools.pin.open.system"].label.contains("Unpin") }
        XCTAssertTrue(app.buttons["quickTools.row.open.overview"].isSelected)
        XCTAssertTrue(calls.isEmpty)
    }

    func testCommandKNeverCoversAnUpdateReview() {
        launch("quick-tools")
        searchFor("contacts")
        app.typeKey(.return, modifierFlags: [])
        wait { self.app.buttons["updates.all"].exists && self.app.buttons["updates.all"].isEnabled }
        app.buttons["updates.all"].click()
        XCTAssertTrue(app.buttons["updateReview.confirm"].waitForExistence(timeout: 5))
        // The palette refuses to open over a live review; the review stays answerable.
        app.typeKey("k", modifierFlags: .command)
        XCTAssertFalse(search.waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["updateReview.confirm"].exists)
        app.typeKey(.escape, modifierFlags: [])
        wait { !self.app.buttons["updateReview.confirm"].exists }
        XCTAssertFalse(calls.contains { $0.hasPrefix("upgrade:") })
    }

    func testCompactWindowAndWebsiteThemePalette() {
        launch("quick-tools", theme: "Website", compact: true)
        XCTAssertLessThanOrEqual(app.windows["main"].frame.width, 961)
        openPalette()
        screenshot("Quick tools — compact Website theme")
        XCTAssertTrue(search.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(calls.isEmpty)
    }
}
