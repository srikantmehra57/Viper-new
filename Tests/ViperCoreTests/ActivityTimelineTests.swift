import Foundation
import XCTest
@testable import ViperCore

final class ActivityTimelineTests: XCTestCase {
    private func install(_ name: String, outcome: String, update: Bool, detail: String = "log /tmp/tool") -> InstallJournalEntry {
        InstallJournalEntry(date: Date(timeIntervalSince1970: 100), appID: update ? "update:\(name)" : name, appName: name, source: "Homebrew",
                            package: name, runtime: "/opt/homebrew/bin/brew", outcome: outcome, version: "2", detail: detail)
    }

    private func removal(_ name: String, items: [(String, String, String?)], date: TimeInterval = 200) -> RemovalJournalEntry {
        .init(date: Date(timeIntervalSince1970: date), name: name, items: items.map {
            RemovalJournalEntry.Item(path: $0.0, kind: "Files", outcome: $0.1, trashPath: $0.2, detail: "")
        })
    }

    func testUpdatesAndQuitsCannotBeRolledBack() {
        let memory = MemoryJournalEntry(date: Date(timeIntervalSince1970: 50), name: "Helper", path: "/Applications/Helper.app", bundleID: nil, footprint: 10, outcome: "Quit", forced: false)
        let events = ActivityTimeline.events(installs: [install("Wget", outcome: "Updated", update: true), install("Ripgrep", outcome: "Failed", update: false)],
                                             removals: [], memory: [memory])
        XCTAssertTrue(events.allSatisfy { $0.restore == nil && !$0.canRollBack })
        XCTAssertEqual(events.first { $0.title == "Wget" }?.kind, .update)
        XCTAssertTrue(events.first { $0.title == "Wget" }?.log.contains("cannot undo") == true)
        XCTAssertEqual(events.first { $0.title == "Ripgrep" }?.tone, .failed)
        XCTAssertEqual(events.first { $0.title == "Helper" }?.kind, .memory)
    }

    func testPutBackRequiresARecordedTrashCopyAndALaterPutBackRemovesIt() {
        let removed = removal("Cleanup", items: [("/Users/a/file.txt", "Removed", "/Users/a/.Trash/file.txt"), ("/Users/a/gone.txt", "Failed", nil), ("/Users/a/skip.txt", "Skipped", nil)])
        let events = ActivityTimeline.events(installs: [], removals: [removed], memory: [])
        XCTAssertEqual(events.first { $0.title == "file.txt" }?.restore?.trashPath, "/Users/a/.Trash/file.txt")
        XCTAssertNil(events.first { $0.title == "gone.txt" }?.restore)
        XCTAssertEqual(events.first { $0.title == "gone.txt" }?.tone, .failed)
        XCTAssertEqual(events.first { $0.title == "skip.txt" }?.tone, .partial)
        let putBack = removal("Cleanup (put back)", items: [("/Users/a/file.txt", "Put back", "/Users/a/.Trash/file.txt")], date: 300)
        let after = ActivityTimeline.events(installs: [], removals: [removed, putBack], memory: [])
        XCTAssertNil(after.first { $0.title == "file.txt" && $0.outcome == "Removed" }?.restore)
        XCTAssertEqual(after.first { $0.outcome == "Put back" }?.tone, .restored)
    }

    func testInterruptedWorkStaysVisibleWithoutPromisingPackageRollback() throws {
        let runtime = PackageRuntime(manager: .homebrew, executable: URL(fileURLWithPath: "/opt/homebrew/bin/brew"))
        let request = try XCTUnwrap(PackageRequest(method: .homebrewFormula, package: "wget", runtime: runtime))
        var operation = PackageOperation(kind: .update, items: [.init(id: "1", name: "wget", request: request)])
        operation.items[0].state = .started
        let transaction = RemovalTransaction(name: "Big cleanup", items: [])
        let events = ActivityTimeline.events(installs: [], removals: [], memory: [], unfinishedRemovals: [transaction], unfinishedPackages: [operation])
        XCTAssertTrue(events.contains { $0.tone == .interrupted && $0.title == "Update interrupted" && !$0.canRollBack })
        XCTAssertTrue(events.contains { $0.title == "Big cleanup" && $0.outcome == "Interrupted" })
        let restorable = ActivityTimeline.matching(events, query: "wget", filter: .interrupted)
        XCTAssertEqual(restorable.map(\.title), ["Update interrupted"])
    }

    func testExportCanRedactPaths() {
        let events = ActivityTimeline.events(installs: [install("Wget", outcome: "Installed", update: false, detail: "saved /Users/a/Library/log")], removals: [], memory: [])
        let plain = ActivityTimeline.exportText(events, redactPaths: false)
        XCTAssertTrue(plain.contains("/Users/a/Library/log"))
        XCTAssertTrue(plain.contains("Cannot be rolled back"))
        let hidden = ActivityTimeline.exportText(events, redactPaths: true)
        XCTAssertFalse(hidden.contains("/Users/a"))
        XCTAssertTrue(hidden.contains("[path]"))
        XCTAssertTrue(hidden.contains("Wget"))
        XCTAssertEqual(ActivityTimeline.redacted("see ~/Library/Caches and /tmp/a"), "see [path] and [path]")
    }

    func testRestoreMovesOnlyTheRecordedTrashCopy() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("viper-activity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let original = root.appendingPathComponent("note.txt")
        let trash = root.appendingPathComponent("trashed.txt")
        try Data("hello".utf8).write(to: trash)
        let identity = try XCTUnwrap(FileIdentity.read(trash))
        XCTAssertTrue(UninstallExecutor.restore(fromTrash: trash.path, to: original.path, expected: identity))
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: trash.path))
        try Data("other".utf8).write(to: trash)
        XCTAssertFalse(UninstallExecutor.restore(fromTrash: trash.path, to: original.path, expected: identity))
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.path))
        XCTAssertFalse(UninstallExecutor.restore(fromTrash: "", to: original.path, expected: identity))
    }

    func testReDeletingRestoredPathStillOffersPutBackForLaterRemoval() {
        let firstRemoval = removal("First cleanup", items: [("/Users/a/file.txt", "Removed", "/Users/a/.Trash/file.txt")], date: 100)
        let putBack = removal("First cleanup (put back)", items: [("/Users/a/file.txt", "Put back", "/Users/a/.Trash/file.txt")], date: 200)
        let secondRemoval = removal("Second cleanup", items: [("/Users/a/file.txt", "Removed", "/Users/a/.Trash/file.txt")], date: 300)
        let events = ActivityTimeline.events(installs: [], removals: [firstRemoval, putBack, secondRemoval], memory: [])

        let firstEvent = events.first { $0.detail == "First cleanup" && $0.outcome == "Removed" }
        let secondEvent = events.first { $0.detail == "Second cleanup" && $0.outcome == "Removed" }
        XCTAssertNil(firstEvent?.restore)
        XCTAssertEqual(secondEvent?.restore?.trashPath, "/Users/a/.Trash/file.txt")
        XCTAssertEqual(secondEvent?.restore?.originalPath, "/Users/a/file.txt")
    }

    func testPrivacyResetsAppearInTimelineWithoutRollbackOption() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("viper-privacy-journal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("privacy-journal.json")

        try PrivacyJournal.append(.init(date: Date(timeIntervalSince1970: 150), appName: "Camera App", bundleIdentifier: "com.example.cam", outcome: "Reset", detail: "Cleared"), to: url)
        try PrivacyJournal.append(.init(date: Date(timeIntervalSince1970: 250), appName: "Mic App", bundleIdentifier: "com.example.mic", outcome: "Failed", detail: "Denied"), to: url)
        let loaded = PrivacyJournal.load(from: url)
        let events = ActivityTimeline.events(installs: [], removals: [], memory: [], privacy: loaded)

        XCTAssertEqual(events.map(\.title), ["Mic App", "Camera App"])
        XCTAssertEqual(events.map(\.kind), [.privacy, .privacy])
        XCTAssertEqual(events.map(\.tone), [.failed, .succeeded])
        XCTAssertTrue(events.allSatisfy { $0.restore == nil && !$0.canRollBack })
        let exported = ActivityTimeline.exportText(events, redactPaths: true)
        XCTAssertTrue(exported.contains("Privacy"))
        XCTAssertTrue(exported.contains("Cannot be rolled back"))
    }
}
