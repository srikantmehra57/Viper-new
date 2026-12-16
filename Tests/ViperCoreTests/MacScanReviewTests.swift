import XCTest
@testable import ViperCore

final class MacScanReviewTests: XCTestCase {
    private func item(_ path: String, _ bytes: Int64, reason: String = "Cache") -> MacScanConsolidator.SourceItem {
        .init(path: path, name: URL(fileURLWithPath: path).lastPathComponent, bytes: bytes, reason: reason)
    }

    private func phases(_ finished: MacScanCheck...) -> [MacScanCheck: MacScanPhase] {
        var result: [MacScanCheck: MacScanPhase] = [:]
        for check in MacScanCheck.allCases { result[check] = .finished }
        for check in finished { result[check] = .finished }
        return result
    }

    func testOverlappingPathsAreCountedOnceAndStorageOnlyFilesStayOutOfTheTotal() {
        let junk = MacScanConsolidator.CleanupSlice(items: [item("/tmp/cache", 1_000), item("/tmp/logs", 400)], unavailable: [], kept: 0, inventoryIncomplete: false)
        let leftovers = MacScanConsolidator.CleanupSlice(items: [item("/tmp/a/../cache", 800, reason: "Leftover")], unavailable: [], kept: 1, inventoryIncomplete: false)
        let storage = MacScanConsolidator.StorageSlice(root: "/tmp", fileCount: 3, allocatedBytes: 9_000,
            largestFiles: [item("/tmp/cache/", 1_000), item("/tmp/movie", 5_000), item("/tmp/movie", 5_000)],
            unreadableCount: 2, skippedCloudItems: 1, omittedVolumes: 0, hasLimitedCoverage: true)
        let review = MacScanConsolidator.review(phases: phases(), storage: storage, junk: junk, leftovers: leftovers)
        XCTAssertEqual(review.reclaimableBytes, 1_400)
        XCTAssertEqual(review.items.map(\.path), ["/tmp/cache", "/tmp/logs"])
        XCTAssertEqual(review.items.first?.bytes, 1_000)
        XCTAssertEqual(review.items.first?.foundBy, [.storage, .junk, .leftovers])
        XCTAssertEqual(review.items.first?.reason, "Cache")
        XCTAssertEqual(review.overlapCount, 1)
        XCTAssertEqual(review.matchedStorageFiles, 1)
        XCTAssertEqual(review.storageOnlyCount, 1)
        XCTAssertEqual(review.storageOnlyBytes, 5_000)
        XCTAssertTrue(review.notes.contains { $0.check == .storage && $0.text.contains("2 unreadable") })
        XCTAssertTrue(review.notes.contains { $0.check == .leftovers && $0.text.contains("kept") })
        XCTAssertEqual(MacScanConsolidator.pathKey("/tmp/cache/"), "/tmp/cache")
    }

    func testNegativeSizesAndEmptyPathsDoNotInflateTheTotal() {
        let junk = MacScanConsolidator.CleanupSlice(items: [item("/tmp/cache", -20), item("", 80)], unavailable: [], kept: 0, inventoryIncomplete: false)
        let review = MacScanConsolidator.review(phases: phases(), junk: junk)
        XCTAssertEqual(review.items.count, 1)
        XCTAssertEqual(review.reclaimableBytes, 0)
    }

    func testIncompleteLeftoversStayOutOfTheTotalAndRemainVisible() {
        let leftovers = MacScanConsolidator.CleanupSlice(items: [item("/tmp/secret", 4_000)], unavailable: ["/Users/fixture/Library"], kept: 2, inventoryIncomplete: true)
        let review = MacScanConsolidator.review(phases: phases(), leftovers: leftovers)
        XCTAssertTrue(review.items.isEmpty)
        XCTAssertEqual(review.reclaimableBytes, 0)
        XCTAssertTrue(review.notes.contains { $0.text.contains("could not be fully checked") })
        XCTAssertTrue(review.notes.contains { $0.text.contains("could not be read") })
        XCTAssertTrue(review.everyCheckFinished)
    }

    func testUnfinishedChecksDoNotUseStaleFindingsAndStayInCoverage() {
        let junk = MacScanConsolidator.CleanupSlice(items: [item("/tmp/cache", 50)], unavailable: [], kept: 0, inventoryIncomplete: false)
        var phases = phases()
        phases[.junk] = .running
        phases[.storage] = .cancelled("Storage scan cancelled. No files were changed.")
        phases[.system] = .failed("The system reading couldn't finish.")
        let system = MacScanConsolidator.SystemSlice(concerns: [.init(id: "thermal", title: "Hot", detail: "Old reading")], missing: ["Battery"], checkedSignals: 1)
        let review = MacScanConsolidator.review(phases: phases, junk: junk, system: system)
        XCTAssertTrue(review.items.isEmpty)
        XCTAssertTrue(review.systemConcerns.isEmpty)
        XCTAssertFalse(review.everyCheckFinished)
        XCTAssertFalse(review.everyCheckSettled)
        XCTAssertTrue(review.notes.contains { $0.check == .storage && $0.text.contains("cancelled") })
        XCTAssertTrue(review.notes.contains { $0.check == .system && $0.text.contains("couldn't finish") })
        XCTAssertFalse(review.notes.contains { $0.check == .junk })
    }

    func testCancelledUpdatesKeepPartialResultsSeparateFromCatalogNotices() {
        var phases = phases()
        phases[.updates] = .cancelled("Update check cancelled. Partial results stay visible.")
        let updates = MacScanConsolidator.UpdateSlice(confirmed: 2, failedChecks: 1, catalogNotices: 3, notCovered: 4)
        let review = MacScanConsolidator.review(phases: phases, updates: updates)
        XCTAssertEqual(review.confirmedUpdates, 2)
        XCTAssertEqual(review.catalogNotices, 3)
        XCTAssertEqual(review.failedUpdateChecks, 1)
        XCTAssertEqual(review.appsNotCovered, 4)
        XCTAssertTrue(review.notes.contains { $0.check == .updates && $0.text.contains("cancelled") })
        XCTAssertTrue(review.notes.contains { $0.check == .updates && $0.text.contains("could not be checked") })
        XCTAssertTrue(review.notes.contains { $0.check == .updates && $0.text.contains("outside") })
    }

    func testAFinishedSystemReadingKeepsConcernsAndMissingSignalsVisible() {
        let system = MacScanConsolidator.SystemSlice(concerns: [.init(id: "disk", title: "The startup drive reports a failing check", detail: "Back up.")],
                                                     missing: ["Startup drive SMART status"], checkedSignals: 2)
        let review = MacScanConsolidator.review(phases: phases(), system: system)
        XCTAssertEqual(review.systemConcerns.map(\.id), ["disk"])
        XCTAssertTrue(review.notes.contains { $0.text.contains("SMART") })
        XCTAssertTrue(review.everyCheckFinished)
        let unknown = MacScanConsolidator.review(phases: phases(), system: .init(concerns: [], missing: [], checkedSignals: 0))
        XCTAssertTrue(unknown.notes.contains { $0.text.contains("could not be confirmed") })
    }

    func testAQuietFinishedScanHasNoCoverageGaps() {
        let review = MacScanConsolidator.review(phases: phases(),
            storage: .init(root: "/tmp", fileCount: 0, allocatedBytes: 0, largestFiles: [], unreadableCount: 0, skippedCloudItems: 0, omittedVolumes: 0, hasLimitedCoverage: false),
            junk: .init(items: [], unavailable: [], kept: 0, inventoryIncomplete: false),
            leftovers: .init(items: [], unavailable: [], kept: 0, inventoryIncomplete: false),
            updates: .init(confirmed: 0, failedChecks: 0, catalogNotices: 0, notCovered: 0),
            system: .init(concerns: [], missing: [], checkedSignals: 3))
        XCTAssertTrue(review.notes.isEmpty)
        XCTAssertEqual(review.reclaimableBytes, 0)
        XCTAssertTrue(review.everyCheckFinished)
        XCTAssertTrue(review.everyCheckSettled)
    }
}
