import Foundation
import XCTest
@testable import Viper
@testable import ViperCore

@MainActor
final class AppModelSystemTests: XCTestCase {
    private enum FixtureError: Error { case failed }
    private actor Reader {
        var calls = 0
        func read(slow: Bool = false) async throws -> SystemSnapshot {
            calls += 1
            try await Task.sleep(nanoseconds: slow ? 30_000_000_000 : 40_000_000)
            return .init(hardware: .init(modelName: "Fixture Mac"), thermal: .nominal)
        }
    }
    private var root: URL!
    private var suite = ""
    override func setUp() async throws {
        suite = "viper-system-tests-" + UUID().uuidString
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var env = AppEnvironment(supportDirectory: root.appendingPathComponent("support"), cachesDirectory: root.appendingPathComponent("cache"), defaults: UserDefaults(suiteName: suite)!)
        env.systemIntegration = false
        env.readSystem = { XCTFail("Unexpected system read"); throw FixtureError.failed }
        env.copySystemReport = { _ in XCTFail("Unexpected clipboard request") }
        AppEnvironment.current = env
    }
    override func tearDown() async throws {
        AppEnvironment.current = .live
        try? FileManager.default.removeItem(at: root)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }
    private func until(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return true
    }

    func testLaunchDoesNotCollectHardwareAndOpeningPageDeduplicatesReads() async {
        let reader = Reader()
        AppEnvironment.current.readSystem = { try await reader.read() }
        let model = AppModel()
        var count = await reader.calls
        XCTAssertEqual(count, 0)
        model.loadSystemIfNeeded()
        model.refreshSystem()
        model.loadSystemIfNeeded()
        XCTAssertTrue(model.readingSystem)
        let ended = await until { model.systemReadTask == nil }
        XCTAssertTrue(ended)
        count = await reader.calls
        XCTAssertEqual(count, 1)
        XCTAssertEqual(model.systemState.snapshot?.hardware.modelName, "Fixture Mac")
        model.loadSystemIfNeeded()
        XCTAssertFalse(model.readingSystem)
        count = await reader.calls
        XCTAssertEqual(count, 1)
    }

    func testFailedRefreshPreservesSnapshotAndEndsBusyState() async {
        let model = AppModel()
        let saved = SystemSnapshot(checkedAt: Date(timeIntervalSince1970: 100), hardware: .init(modelName: "Saved Mac"))
        model.systemState.snapshot = saved
        AppEnvironment.current.readSystem = { throw FixtureError.failed }
        model.refreshSystem()
        let ended = await until { model.systemReadTask == nil }
        XCTAssertTrue(ended)
        XCTAssertEqual(model.systemState.snapshot, saved)
        XCTAssertTrue(model.systemState.message?.contains("previous reading") == true)
        XCTAssertFalse(model.readingSystem)
        XCTAssertNil(model.operations.blocker(for: .systemCheck))
    }

    func testCancelledRefreshUnwindsAndDoesNotReplacePreviousReading() async {
        let reader = Reader()
        AppEnvironment.current.readSystem = { try await reader.read(slow: true) }
        let model = AppModel()
        let saved = SystemSnapshot(hardware: .init(modelName: "Previous Mac"))
        model.systemState.snapshot = saved
        model.refreshSystem()
        model.cancelSystemReading()
        let ended = await until { model.systemReadTask == nil }
        XCTAssertTrue(ended)
        XCTAssertEqual(model.systemState.snapshot, saved)
        XCTAssertFalse(model.readingSystem)
        XCTAssertTrue(model.systemState.message?.contains("cancelled") == true)
    }

    func testQuitCancelsTheReaderAndRepliesAfterItsBusyStateSettles() async {
        let reader = Reader()
        AppEnvironment.current.readSystem = { try await reader.read(slow: true) }
        let model = AppModel()
        model.refreshSystem()
        var replied = false
        XCTAssertTrue(model.prepareForQuit { replied = true })
        let ended = await until { replied && !model.readingSystem }
        XCTAssertTrue(ended)
        XCTAssertNil(model.systemReadTask)
    }

    func testCopyReportUsesInjectedClipboardAndSnapshotTime() {
        let model = AppModel()
        model.systemState.snapshot = .init(checkedAt: Date(timeIntervalSince1970: 123), hardware: .init(modelName: "Fixture Mac"))
        var copied = ""
        AppEnvironment.current.copySystemReport = { copied = $0 }
        model.copySystemReport()
        XCTAssertTrue(copied.contains("Fixture Mac"))
        XCTAssertTrue(copied.contains("Read at:"))
        XCTAssertTrue(copied.contains("Health signals could not be confirmed"))
        XCTAssertTrue(model.systemState.copied)
    }

    func testLeavingSystemPageDoesNotCancelMacScanSystemCheck() async {
        let reader = Reader()
        AppEnvironment.current.readSystem = { try await reader.read() }
        let model = AppModel()
        let token = UUID()
        model.macScan = .fresh()
        model.macScanTokens[.system] = token
        model.macScan.phases[.system] = .running
        model.refreshSystem(macScanToken: token)
        model.cancelStandaloneSystemReading()
        XCTAssertTrue(model.readingSystem)
        let settled = await until { model.systemReadTask == nil }
        XCTAssertTrue(settled)
        XCTAssertEqual(model.macScan.phases[.system], .finished)

        // A standalone reading is cancelled when leaving the page.
        AppEnvironment.current.readSystem = { try await reader.read(slow: true) }
        model.refreshSystem()
        XCTAssertTrue(model.readingSystem)
        model.cancelStandaloneSystemReading()
        let cancelled = await until { model.systemReadTask == nil }
        XCTAssertTrue(cancelled)
        XCTAssertTrue(model.systemState.message?.contains("cancelled") == true)
    }

    func testStartupItemsLoadRegistersOperationCoordinatorLock() async throws {
        let model = AppModel()
        let gate = Reader()
        let report = StartupReport(items: [], unavailable: [], bounded: false, statusKnown: true)
        AppEnvironment.current.readStartupItems = {
            _ = try await gate.read()
            return report
        }
        model.loadStartupItems()
        XCTAssertTrue(model.startupItems.loading)
        XCTAssertTrue(model.operations.isActive(.startupInventory))
        XCTAssertNotNil(model.operations.blocker(for: .startupInventory))
        XCTAssertNotNil(model.operations.blocker(for: .resetSettings))
        model.loadStartupItems()

        // The inventory task may not have reached the reader yet. Count both
        // requests once the read has settled, regardless of task scheduling.
        let finished = await until { !model.startupItems.loading }
        XCTAssertTrue(finished)
        let count = await gate.calls
        XCTAssertEqual(count, 1)
        XCTAssertFalse(model.operations.isActive(.startupInventory))
        XCTAssertEqual(model.startupItems.report, report)
    }
}
