import XCTest
@testable import ViperCore

final class StorageGrowthTests: XCTestCase {
    private let MB: Int64 = 1_000_000

    private func summary(root: String = "/Users/x", completedAt: Date, folders: [(String, Int64)], limited: Bool = false) -> StoredScanSummary {
        StoredScanSummary(root: root, completedAt: completedAt, files: 1, logicalBytes: 0, allocatedBytes: 0,
                          categories: [:], largestFolders: folders.map { .init(name: URL(fileURLWithPath: $0.0).lastPathComponent, path: $0.0, files: 0, allocatedBytes: $0.1) },
                          hasLimitedCoverage: limited)
    }

    func testExactGrowthFiltering() {
        let earlier = summary(completedAt: Date(timeIntervalSinceNow: -86_400), folders: [("/a", 500 * MB), ("/b", 300 * MB), ("/c", 100 * MB)])
        let now = summary(completedAt: Date(), folders: [("/a", 650 * MB), ("/b", 350 * MB), ("/c", 50 * MB)])
        let grown = StorageGrowth.compare(previous: earlier, current: now)
        XCTAssertEqual(grown?.map(\.path), ["/a"])
        XCTAssertEqual(grown?.first?.growth, 150 * MB)
        XCTAssertEqual(grown?.first?.isLowerBound, false)
    }

    func testLowerBoundWhenPreviousListWasFullOrMissingEntry() {
        // Full previous list (12 entries, smallest 200 MB): a new 500 MB folder grew at least 300 MB.
        let full = summary(completedAt: Date(timeIntervalSinceNow: -86_400), folders: (0..<12).map { ("/old\($0)", Int64(220 - $0) * MB) })
        let now = summary(completedAt: Date(), folders: (0..<12).map { ("/old\($0)", Int64(220 - $0) * MB) } + [("/new", 500 * MB)])
        let grown = StorageGrowth.compare(previous: full, current: now)
        XCTAssertEqual(grown?.map(\.path), ["/new"])
        XCTAssertEqual(grown?.first?.growth, 500 * MB - 209 * MB)
        XCTAssertEqual(grown?.first?.isLowerBound, true)

        // Short previous list: an unlisted folder counts its whole size as growth.
        let sparse = summary(completedAt: Date(timeIntervalSinceNow: -86_400), folders: [("/a", 500 * MB), ("/b", 300 * MB), ("/c", 200 * MB)])
        let later = summary(completedAt: Date(), folders: [("/a", 500 * MB), ("/d", 150 * MB)])
        let sparseGrown = StorageGrowth.compare(previous: sparse, current: later)
        XCTAssertEqual(sparseGrown?.map(\.path), ["/d"])
        XCTAssertEqual(sparseGrown?.first?.growth, 150 * MB)
    }

    func testIncomparableScansReturnNil() {
        let earlier = summary(completedAt: Date(timeIntervalSinceNow: -86_400), folders: [("/a", 500 * MB)])
        let now = summary(completedAt: Date(), folders: [("/a", 700 * MB)])
        XCTAssertNil(StorageGrowth.compare(previous: earlier, current: summary(root: "/Users/other", completedAt: Date(), folders: [("/a", 700 * MB)])))
        XCTAssertNil(StorageGrowth.compare(previous: now, current: earlier))
        XCTAssertNil(StorageGrowth.compare(previous: now, current: now))
    }

    func testSortedByGrowthDescending() {
        let earlier = summary(completedAt: Date(timeIntervalSinceNow: -86_400), folders: [("/a", 100 * MB), ("/b", 100 * MB)])
        let now = summary(completedAt: Date(), folders: [("/a", 250 * MB), ("/b", 400 * MB)])
        XCTAssertEqual(StorageGrowth.compare(previous: earlier, current: now)?.map(\.path), ["/b", "/a"])
    }

    func testComparisonIsIncompleteReflectsCoverage() {
        let earlier = summary(completedAt: Date(timeIntervalSinceNow: -86_400), folders: [], limited: true)
        let now = summary(completedAt: Date(), folders: [])
        XCTAssertTrue(StorageGrowth.comparisonIsIncomplete(previous: earlier, current: now))
        XCTAssertFalse(StorageGrowth.comparisonIsIncomplete(previous: summary(completedAt: earlier.completedAt, folders: []), current: now))
    }
}

final class UpdateCheckSummaryTests: XCTestCase {
    private let brew = URL(fileURLWithPath: "/opt/homebrew/bin/brew")

    private func update(_ name: String, available: String = "2.0") -> AvailableUpdate {
        AvailableUpdate(name: name, package: name, installed: "1.0", available: available,
                        source: .homebrew, executable: brew, isCask: false, storeURL: nil)
    }

    func testSummaryCountsAndRoundtrip() throws {
        let ignoredUpdate = update("ignored", available: "9.9")
        let report = UpdateReport(updates: [update("a"), update("b"), ignoredUpdate],
                                  sources: [.init(target: .init(source: .homebrew, identifier: nil, name: "Homebrew"), detail: "ok", succeeded: true),
                                            .init(target: .init(source: .npm, identifier: nil, name: "npm"), detail: "nope", succeeded: false)],
                                  checkedAt: Date(timeIntervalSince1970: 1_727_000_000), notCovered: ["App"],
                                  catalogNotices: [AvailableUpdate(name: "App", package: "com.x.app", installed: "1.0", available: "2.0",
                                                                   source: .appStore, executable: nil, isCask: false, storeURL: URL(string: "macappstore://x"))])
        let summary = UpdateCheckSummary(report: report, ignored: [ignoredUpdate.ignoreKey])
        XCTAssertEqual(summary.confirmedUpdates, 2)
        XCTAssertEqual(summary.failedChecks, 1)
        XCTAssertEqual(summary.catalogNotices, 1)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("viper-test-\(UUID().uuidString)/update-summary.json")
        try summary.save(to: url)
        XCTAssertEqual(UpdateCheckSummary.load(from: url), summary)
        XCTAssertNil(UpdateCheckSummary.load(from: url.deletingLastPathComponent().appendingPathComponent("missing.json")))
    }
}
