import Foundation
import XCTest
@testable import Viper
@testable import ViperCore

final class OverviewContentTests: XCTestCase {
    private func scan(bytes: Int64 = 100, categories: [String: Int64] = [:], date: Date = Date(timeIntervalSince1970: 100)) -> StoredScanSummary {
        .init(root: "/fixture", completedAt: date, files: 5, logicalBytes: bytes, allocatedBytes: bytes,
              categories: categories, largestFolders: [], hasLimitedCoverage: false)
    }

    func testCompositionKeepsUnclassifiedSpaceAndDoesNotInventCategories() {
        let slices = OverviewContent.storageSlices(scan(categories: ["Documents": 40, "Video": 30, "Images": -4]))
        XCTAssertEqual(slices.map(\.title), ["Documents", "Video", "Unclassified"])
        XCTAssertEqual(slices.map(\.bytes), [40, 30, 30])
        XCTAssertEqual(slices.reduce(0) { $0 + $1.fraction }, 1, accuracy: 0.000001)
        XCTAssertTrue(OverviewContent.storageSlices(scan(bytes: 0, categories: ["Documents": 100])).isEmpty)
    }

    func testCompositionBoundsInconsistentAndExtremeSavedCounts() {
        let slices = OverviewContent.storageSlices(scan(bytes: 50, categories: ["Documents": 100, "Video": 100]))
        XCTAssertEqual(slices.reduce(0) { $0 + $1.fraction }, 1, accuracy: 0.000001)
        let extreme = OverviewContent.storageSlices(scan(bytes: .max))
        XCTAssertEqual(extreme.first?.bytes, .max)
        XCTAssertEqual(extreme.first?.fraction, 1)
        let overflow = OverviewContent.storageSlices(scan(bytes: .max, categories: ["Documents": .max, "Video": .max]))
        XCTAssertEqual(overflow.reduce(0) { $0 + $1.fraction }, 1, accuracy: 0.000001)
    }

    func testActivityCombinesDatedResultsAndPreservesFailureOutcomes() {
        let failed = InstallJournalEntry(date: Date(timeIntervalSince1970: 300), appID: "update:tool", appName: "Tool", source: "npm",
            package: "tool", runtime: "/fixture/npm", outcome: "Failed", version: nil, detail: "Offline")
        let old = InstallJournalEntry(date: Date(timeIntervalSince1970: 20), appID: "app", appName: "App", source: "Homebrew",
            package: "app", runtime: "/fixture/brew", outcome: "Installed", version: "1.0", detail: "Done")
        let check = UpdateCheckSummary(report: .init(checkedAt: Date(timeIntervalSince1970: 200)), ignored: [])
        let result = OverviewContent.activity(scan: scan(), check: check, journal: [old, failed], limit: 3)
        XCTAssertEqual(result.map(\.title), ["Tool", "App update check", "Storage scan"])
        XCTAssertEqual(result.first?.outcome, "Failed")
        XCTAssertEqual(result.first?.tone, .attention)
        XCTAssertTrue(OverviewContent.activity(scan: nil, check: nil, journal: [], limit: 5).isEmpty)
        XCTAssertTrue(OverviewContent.activity(scan: scan(), check: check, journal: [old], limit: 0).isEmpty)
    }

    func testActivityMarksAlreadyCurrentUpdatesGoodAndPartialScansAttention() {
        let current = InstallJournalEntry(date: Date(timeIntervalSince1970: 300), appID: "update:git", appName: "Git", source: "Homebrew",
                                          package: "git", runtime: "/opt/homebrew/bin/brew", outcome: "Already up to date", version: "2.45.0", detail: "")
        let partial = StoredScanSummary(root: "/fixture", completedAt: Date(timeIntervalSince1970: 250), files: 3, logicalBytes: 50,
                                        allocatedBytes: 50, categories: [:], largestFolders: [], hasLimitedCoverage: true)
        let result = OverviewContent.activity(scan: partial, check: nil, journal: [current], limit: 5)
        XCTAssertEqual(result.map(\.title), ["Git", "Storage scan"])
        XCTAssertEqual(result.first?.tone, .good)
        XCTAssertEqual(result.last?.outcome, "Partial")
        XCTAssertEqual(result.last?.tone, .attention)
    }
}
