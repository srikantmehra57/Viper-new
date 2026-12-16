import Foundation
import XCTest
@testable import ViperCore

final class DuplicateFinderTests: XCTestCase {
    private var root: URL!
    private let manager = FileManager.default

    override func setUpWithError() throws {
        root = manager.temporaryDirectory.appendingPathComponent("viper-duplicates-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? manager.removeItem(at: root) }
    }

    @discardableResult
    private func write(_ name: String, bytes: [UInt8], modified: Date? = nil) throws -> URL {
        let url = root.appendingPathComponent(name)
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: url)
        if let modified { try manager.setAttributes([.modificationDate: modified], ofItemAtPath: url.path) }
        return url
    }

    private actor ProgressLog {
        private(set) var updates: [DuplicateProgress] = []
        func append(_ update: DuplicateProgress) {
            if update.phase == .hashing { updates.append(update) }
        }
    }

    func testHashProgressCoversAllSizeGroupsAndExcludesUniqueSizes() async throws {
        for size in [1, 2] {
            for suffix in ["a", "b"] {
                try write("\(size)-\(suffix)", bytes: Array(repeating: 42, count: size))
            }
        }
        try write("unique", bytes: [1, 2, 3])
        let log = ProgressLog()
        let report = try await DuplicateFinder.find(root: root) { await log.append($0) }
        let updates = await log.updates
        XCTAssertEqual(report.filesHashed, 4)
        XCTAssertEqual(updates.first?.hashed, 0)
        XCTAssertEqual(updates.last?.hashed, report.filesHashed)
        XCTAssertTrue(updates.allSatisfy { $0.candidates == 4 && $0.filesSeen == 5 })
        XCTAssertTrue(zip(updates, updates.dropFirst()).allSatisfy { $0.hashed < $1.hashed })
    }

    func testIdenticalBytesGroupTogetherAndTheOlderFileIsKept() async throws {
        let older = Date(timeIntervalSince1970: 1_500_000_000)
        let newer = Date(timeIntervalSince1970: 1_700_000_000)
        let original = try write("Photos/one.bin", bytes: Array(repeating: 4, count: 256), modified: older)
        let copy = try write("Photos/two.bin", bytes: Array(repeating: 4, count: 256), modified: newer)
        let report = try await DuplicateFinder.find(root: root)
        let group = try XCTUnwrap(report.groups.first)
        XCTAssertEqual(report.groups.count, 1)
        XCTAssertEqual(group.files.first { $0.retained }?.url.lastPathComponent, "one.bin")
        XCTAssertEqual(group.extras.map(\.url.lastPathComponent), ["two.bin"])
        XCTAssertEqual(group.files.map(\.digest).uniqued(), [group.digest])
        XCTAssertEqual(group.reclaimableBytes, group.extras.first?.allocatedBytes)
        XCTAssertGreaterThan(report.reclaimableBytes, 0)
        XCTAssertNil(DuplicateCleanup.item(for: try XCTUnwrap(group.files.first { $0.retained }), home: root))
        let extra = try XCTUnwrap(group.extras.first)
        XCTAssertNotNil(DuplicateCleanup.item(for: extra, home: root))
        try Data(Array(repeating: 9, count: 256)).write(to: copy)
        try manager.setAttributes([.modificationDate: Date()], ofItemAtPath: copy.path)
        XCTAssertNil(DuplicateCleanup.item(for: extra, home: root))
        XCTAssertEqual(original.lastPathComponent, "one.bin")
    }

    func testSameSizeWithDifferentBytesIsNotACopy() async throws {
        try write("a.bin", bytes: Array(repeating: 1, count: 128))
        try write("b.bin", bytes: Array(repeating: 2, count: 128))
        let report = try await DuplicateFinder.find(root: root)
        XCTAssertTrue(report.groups.isEmpty)
        XCTAssertEqual(report.filesHashed, 2)
        XCTAssertEqual(report.reclaimableBytes, 0)
    }

    func testHardLinksAndSymlinksAreNotExtraCopies() async throws {
        let original = try write("original.bin", bytes: Array(repeating: 12, count: 64))
        try manager.linkItem(at: original, to: root.appendingPathComponent("hardlink.bin"))
        try manager.createSymbolicLink(at: root.appendingPathComponent("alias.bin"), withDestinationURL: original)
        let report = try await DuplicateFinder.find(root: root)
        XCTAssertTrue(report.groups.isEmpty)
        XCTAssertEqual(report.skippedHardLinks, 1)
        XCTAssertGreaterThanOrEqual(report.skippedLinks, 1)
    }

    func testEmptyFilesAndExcludedFoldersDoNotBecomeGroups() async throws {
        try write("empty-a.bin", bytes: [])
        try write("empty-b.bin", bytes: [])
        try write("keep/copy.bin", bytes: Array(repeating: 3, count: 32))
        try write("skip/copy.bin", bytes: Array(repeating: 3, count: 32))
        let report = try await DuplicateFinder.find(root: root, excluding: [root.appendingPathComponent("skip")])
        XCTAssertTrue(report.groups.isEmpty)
    }

    func testZeroReclaimableGroupWithOnlyKeptExtraIsExcluded() async throws {
        _ = try write("older.bin", bytes: Array(repeating: 5, count: 32), modified: Date(timeIntervalSince1970: 1_000))
        let newer = try write("newer.bin", bytes: Array(repeating: 5, count: 32), modified: Date(timeIntervalSince1970: 2_000))
        let report = try await DuplicateFinder.find(root: root, kept: [newer.path])
        XCTAssertTrue(report.groups.isEmpty)
        XCTAssertEqual(report.reclaimableBytes, 0)
    }

    func testThreeCopiesWithOneKeptKeepsGroupAndExcludesKeptFile() async throws {
        let older = try write("older.bin", bytes: Array(repeating: 5, count: 64), modified: Date(timeIntervalSince1970: 1_000))
        let keptCopy = try write("kept.bin", bytes: Array(repeating: 5, count: 64), modified: Date(timeIntervalSince1970: 1_500))
        let extraCopy = try write("extra.bin", bytes: Array(repeating: 5, count: 64), modified: Date(timeIntervalSince1970: 2_000))
        let report = try await DuplicateFinder.find(root: root, kept: [keptCopy.path])
        let group = try XCTUnwrap(report.groups.first)
        let extra = try XCTUnwrap(group.extras.first)
        XCTAssertEqual(group.files.first { $0.retained }?.url.lastPathComponent, "older.bin")
        XCTAssertTrue(group.files.contains { $0.kept && !$0.retained && $0.url.lastPathComponent == "kept.bin" })
        XCTAssertEqual(group.extras.map(\.url.lastPathComponent), ["extra.bin"])
        XCTAssertEqual(group.reclaimableBytes, extra.allocatedBytes)
        XCTAssertNil(DuplicateCleanup.item(for: try XCTUnwrap(group.files.first { $0.retained }), home: root))
        XCTAssertNil(DuplicateCleanup.item(for: try XCTUnwrap(group.files.first { $0.kept }), home: root))
        XCTAssertNotNil(DuplicateCleanup.item(for: extra, home: root))
        _ = (older, extraCopy)
    }

    func testAnUnknownDateDoesNotReplaceAKnownOriginal() async throws {
        let dated = try write("dated.bin", bytes: Array(repeating: 6, count: 32), modified: Date(timeIntervalSince1970: 1_600_000_000))
        _ = try write("undated.bin", bytes: Array(repeating: 6, count: 32))
        // Clear the second file's modification time so it stays unknown.
        var times = [timeval](repeating: timeval(tv_sec: 0, tv_usec: 0), count: 2)
        times[1].tv_sec = 0
        times[0].tv_sec = 0
        XCTAssertEqual(utimes(root.appendingPathComponent("undated.bin").path, &times), 0)
        let report = try await DuplicateFinder.find(root: root)
        let group = try XCTUnwrap(report.groups.first)
        let retained = try XCTUnwrap(group.files.first { $0.retained })
        if group.files.contains(where: { $0.modified == nil }) {
            XCTAssertEqual(retained.url.lastPathComponent, "dated.bin")
            XCTAssertNotNil(retained.modified)
        } else {
            XCTAssertEqual(retained.url.path, dated.path)
        }
    }

    func testTheSearchStopsRememberingNewSizes() async throws {
        for index in 1...4 {
            try write("file-\(index).bin", bytes: Array(repeating: UInt8(index), count: index))
        }
        let report = try await DuplicateFinder.find(root: root, candidateLimit: 2)
        XCTAssertTrue(report.bounded)
        XCTAssertTrue(report.groups.isEmpty)
        XCTAssertEqual(report.filesHashed, 0)
    }

    func testCancellationDoesNotReturnAReport() async {
        let task = Task.detached { try await DuplicateFinder.find(root: self.root) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("A cancelled search should not finish as a report")
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testHasherRejectsADifferentByteCount() throws {
        let url = try write("sized.bin", bytes: Array(repeating: 1, count: 16))
        let digest = try DuplicateHasher.digest(of: url, expectedBytes: 16)
        XCTAssertEqual(digest?.count, 64)
        XCTAssertNil(try DuplicateHasher.digest(of: url, expectedBytes: 15))
    }

    func testSmallUniqueSingletonsDoNotStarveLargerDuplicates() async throws {
        for index in 1...8 {
            try write("a-unique-\(index).bin", bytes: Array(repeating: UInt8(index), count: index))
        }
        try write("z-big-1.bin", bytes: Array(repeating: 42, count: 1_024))
        try write("z-big-2.bin", bytes: Array(repeating: 42, count: 1_024))
        let report = try await DuplicateFinder.find(root: root, candidateLimit: 4)
        XCTAssertTrue(report.bounded)
        XCTAssertEqual(report.groups.count, 1)
        XCTAssertEqual(report.groups.first?.files.first?.logicalBytes, 1_024)
        XCTAssertEqual(report.groups.first?.extras.count, 1)
    }

    func testLargerDuplicatePairEvictsSmallerPairWhenBucketsReachLimit() async throws {
        try write("a-small-1.bin", bytes: Array(repeating: 1, count: 16))
        try write("a-small-2.bin", bytes: Array(repeating: 1, count: 16))
        try write("z-large-1.bin", bytes: Array(repeating: 2, count: 512))
        try write("z-large-2.bin", bytes: Array(repeating: 2, count: 512))
        let report = try await DuplicateFinder.find(root: root, candidateLimit: 2)
        XCTAssertTrue(report.bounded)
        XCTAssertEqual(report.groups.count, 1)
        XCTAssertEqual(report.groups.first?.files.first?.logicalBytes, 512)
    }

    func testUnreadableSubdirectoryCountsEnumerationErrors() async throws {
        guard geteuid() != 0 else { throw XCTSkip("Permission checks do not restrict root") }
        let locked = root.appendingPathComponent("locked")
        try manager.createDirectory(at: locked, withIntermediateDirectories: true)
        try write("locked/secret.bin", bytes: Array(repeating: 7, count: 64))
        try manager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let report = try await DuplicateFinder.find(root: root)
        XCTAssertGreaterThan(report.unreadableCount, 0)
        XCTAssertTrue(report.hasLimitedCoverage)
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
