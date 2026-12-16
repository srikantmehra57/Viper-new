import Foundation
import XCTest
@testable import ViperCore

final class StorageFileListTests: XCTestCase {
    private func file(_ name: String, bytes: Int64, category: StorageCategory, modified: Date?, opened: Date?, identity: FileIdentity? = nil) -> StorageFile {
        StorageFile(url: URL(fileURLWithPath: "/fixture/\(name)"), logicalBytes: bytes, allocatedBytes: bytes, category: category,
                    identity: identity, modified: modified, opened: opened)
    }

    func testOpenedDateIsNotReplacedByModificationDate() {
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let recent = now.addingTimeInterval(-86_400 * 40)
        let old = now.addingTimeInterval(-86_400 * 800)
        let document = file("notes.pdf", bytes: 50_000_000, category: .documents, modified: recent, opened: nil)
        let archive = file("backup.zip", bytes: 50_000_000, category: .archives, modified: recent, opened: old)
        let byOpened = StorageFileList.match([document, archive], basis: .opened, olderThan: 365, now: now)
        XCTAssertEqual(byOpened.files.map(\.url.lastPathComponent), ["backup.zip"])
        XCTAssertEqual(byOpened.unknownDates, 1)
        let byModified = StorageFileList.match([document, archive], basis: .modified, olderThan: 365, now: now)
        XCTAssertTrue(byModified.files.isEmpty)
        XCTAssertEqual(byModified.unknownDates, 0)
        XCTAssertNil(StorageFileList.timestamp(document, basis: .opened))
        XCTAssertEqual(StorageFileList.timestamp(document, basis: .modified), recent)
    }

    func testUnknownModificationStaysUnknownAndPersonalFilesAreNotSelectedByAge() {
        let identity = FileIdentity(device: 1, inode: 9, mode: 0o100644, byteCount: 80_000_000, modificationSeconds: 1_500_000_000,
                                    modificationNanoseconds: 0, changeSeconds: 1_500_000_000, changeNanoseconds: 0)
        let movie = file("clip.mov", bytes: 80_000_000, category: .video, modified: nil, opened: Date(timeIntervalSince1970: 1_880_000_000), identity: identity)
        XCTAssertEqual(movie.modified, identity.modificationDate)
        XCTAssertNotEqual(movie.opened, movie.modified)
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let missingModified = StorageFile(url: movie.url, logicalBytes: movie.logicalBytes, allocatedBytes: movie.allocatedBytes, category: .video, opened: movie.opened)
        let hidden = StorageFileList.match([missingModified], basis: .modified, olderThan: 30, now: now)
        XCTAssertTrue(hidden.files.isEmpty)
        XCTAssertEqual(hidden.unknownDates, 1)
        let oldMovie = StorageFileList.match([movie], basis: .modified, olderThan: 365, now: now)
        XCTAssertEqual(oldMovie.files.count, 1)
        XCTAssertEqual(oldMovie.files.first?.identity, identity)
        XCTAssertTrue(StorageFileList.isPersonal(.video))
        XCTAssertTrue(StorageFileList.isPersonal(.documents))
        XCTAssertFalse(StorageFileList.isPersonal(.archives))
        XCTAssertTrue(StorageFileList.selection(forAgeOf: oldMovie.files).isEmpty)
    }

    func testKeptPathsDropOutWithoutLosingTheOtherFile() {
        let kept = file("keep.zip", bytes: 20_000_000, category: .archives, modified: Date(timeIntervalSince1970: 1_000), opened: nil)
        let other = file("other.zip", bytes: 20_000_000, category: .archives, modified: Date(timeIntervalSince1970: 1_000), opened: nil)
        let matches = StorageFileList.match([kept, other], excluded: [kept.id])
        XCTAssertEqual(matches.files.map(\.id), [other.id])
        XCTAssertEqual(matches.kept, 1)
    }

    func testCleanupCandidatesKeepIdentityAndDoNotDuplicateAPath() {
        let old = file("old.bin", bytes: 20_000_000, category: .other, modified: Date(timeIntervalSince1970: 1_000), opened: nil)
        let large = file("new.bin", bytes: 90_000_000, category: .other, modified: Date(), opened: nil)
        let result = ScanResult(root: URL(fileURLWithPath: "/fixture"), completedAt: Date(), files: 2, logicalBytes: 110_000_000, allocatedBytes: 110_000_000,
                                categories: [:], largestFiles: [large, old], largestRootFiles: [], largestFolders: [], skippedLinks: 0, skippedCloudItems: 0,
                                duplicateHardLinks: 0, unreadableCount: 0, unreadableExamples: [], omittedVolumes: 0, oldestFiles: [old])
        XCTAssertEqual(result.cleanupCandidates.map(\.id), [large.id, old.id])
        XCTAssertEqual(result.cleanupCandidates.last?.modified, old.modified)
    }
}
