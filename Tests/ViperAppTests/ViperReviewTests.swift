import Foundation
import XCTest
@testable import Viper
@testable import ViperCore

/// Cross-feature safety and recovery regressions. All writes are confined to a
/// per-test fixture and a unique defaults suite. No real Trash or package calls.
@MainActor
final class ViperReviewTests: XCTestCase {
    private var suite = ""
    private var root: URL!
    private var trash: URL!
    private var cache: URL!
    private var model: AppModel!

    override func setUp() async throws {
        suite = "viper-review-" + UUID().uuidString
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(suite)
        let home = root.appendingPathComponent("Home")
        let support = root.appendingPathComponent("support")
        let folder = home.appendingPathComponent("Library/Caches")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("com.example.fixture")
        let destination = root.appendingPathComponent("fake-trash")
        cache = file
        trash = destination
        try Data("sample".utf8).write(to: file)
        let item = RemovalItem(url: file, kind: .caches, confidence: .exact, reason: "Fixture", warning: nil,
                               size: 6, identity: FileIdentity.read(file), signature: try RemovalSignature.read(file),
                               parentPath: folder.path, action: .trash, isRequired: false)
        var env = AppEnvironment(supportDirectory: support, cachesDirectory: root.appendingPathComponent("caches"),
                                 defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        env.systemIntegration = false
        env.homeDirectory = home
        env.temporaryDirectory = root
        env.homebrewPrefixes = []
        env.runningApplications = { [] }
        env.isKnownApplication = { _ in false }
        env.readApplications = { .init(applications: [], searchedFolders: [], unavailableFolders: []) }
        env.commandLineTools = { .init(packages: [], checks: []) }
        env.notCovered = { _ in [] }
        env.readSystem = { SystemSnapshot() }
        env.verifyRecovery = { _, _ in .unknown("Fixture") }
        env.scanStorage = { url, _, _, _, _ in
            ScanResult(root: url, completedAt: Date(), files: 0, logicalBytes: 0, allocatedBytes: 0,
                       categories: [:], largestFiles: [], largestRootFiles: [], largestFolders: [],
                       skippedLinks: 0, skippedCloudItems: 0, duplicateHardLinks: 0,
                       unreadableCount: 0, unreadableExamples: [], omittedVolumes: 0)
        }
        env.scanJunk = { _ in
            CleanupReport(items: [item], kept: [], locations: [folder.path], unavailable: [], completedAt: Date())
        }
        env.scanLeftovers = { _, _, _, _, _, _ in
            CleanupReport(items: [], kept: [], locations: [], unavailable: [], completedAt: Date())
        }
        env.checkUpdates = { enabled, _, _, _, _, _, emit in
            guard enabled else { return }
            let brew = home.appendingPathComponent("bin/brew")
            let update = AvailableUpdate(name: "Fixture", package: "fixture", installed: "1.0", available: "2.0",
                                         source: .homebrew, executable: brew, isCask: false, storeURL: nil)
            let target = UpdateCheckTarget(source: .homebrew, identifier: brew.path, name: "Homebrew")
            await emit(.result(.init(check: .init(target: target, detail: "Checked", succeeded: true), updates: [update])))
            await emit(.sourceFinished(.homebrew))
        }
        env.upgrade = { upgrade, _ in (.updated(upgrade.toVersion), "") }
        env.trash = { url in
            guard url.path == file.path else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
        AppEnvironment.current = env
        model = AppModel()
        model.settings.scanFolders = [home.path]
        model.selectFolder(home)
        model.settings.allowReviewedChanges = true
        model.settings.preselectRebuildableItems = true
        model.settings.checkNpm = false
        model.settings.checkAppStore = false
        model.settings.checkAppUpdaters = false
    }

    override func tearDown() async throws {
        model?.cancelWork()
        model = nil
        AppEnvironment.current = .live
        if let root { try? FileManager.default.removeItem(at: root) }
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func waitUntil(_ done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while !done() {
            guard ContinuousClock.now < deadline else { throw CocoaError(.userCancelled) }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    func testDuplicateKeepsLastMatchingCopyIfRetainedFileChanges() async throws {
        // RemovalPolicy protects /private, including the usual system temp folder.
        // Use a fresh disposable directory inside the checkout's ignored .build.
        let checkout = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let base = checkout.appendingPathComponent(".build")
        let home = base.resolvingSymlinksInPath().appendingPathComponent(suite)
        let folder = home.appendingPathComponent("Documents")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let destination = home.appendingPathComponent("fake-trash")
        AppEnvironment.current.homeDirectory = home
        AppEnvironment.current.trash = { url in
            guard url.deletingLastPathComponent().path == folder.path else { throw CocoaError(.fileWriteUnknown) }
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
        for name in ["a", "b"] { try Data("same".utf8).write(to: folder.appendingPathComponent(name)) }
        model.settings.scanFolders = [folder.path]
        model.selectFolder(folder)
        model.findDuplicates()
        try await waitUntil { !model.findingDuplicates }
        let group = try XCTUnwrap(model.currentDuplicateReport?.groups.first)
        let retained = try XCTUnwrap(group.files.first(where: { $0.retained }))
        let extra = try XCTUnwrap(group.extras.first)
        try XCTSkipIf(StorageCleanup.blockedReason(extra.url, home: home) != nil, "Use a workspace outside protected folders.")
        model.toggleDuplicate(extra)
        try Data("edit".utf8).write(to: retained.url)
        model.cleanDuplicateSelection()
        try await waitUntil { !model.cleaning }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path), "Last matching copy went to fake Trash")
        XCTAssertTrue(FileManager.default.fileExists(atPath: extra.url.path))
    }

    func testQuitDuringCleanupStartsNoNewUpgrade() async throws {
        model.startSmartCare()
        try await waitUntil { model.smartCareStage == .results }
        XCTAssertEqual(model.smartCareUpdates.count, 1)
        model.runSmartCare()
        XCTAssertTrue(model.cleaning)
        var repliedWhileUpdating: Bool?
        XCTAssertTrue(model.prepareForQuit { repliedWhileUpdating = self.model.updating })
        try await waitUntil { repliedWhileUpdating != nil && !model.updating && !model.commandLineLoading }
        XCTAssertEqual(repliedWhileUpdating, false, "Quit reply arrived while the update operation was active")
        XCTAssertTrue(model.updateQueue.isEmpty, "A new upgrade was queued after quit was requested")
    }

    func testDisabledSourceDoesNotContributeToNextRun() async throws {
        model.checkUpdates()
        try await waitUntil { !model.checkingUpdates }
        XCTAssertEqual(model.updateReport?.updates.count, 1)
        model.settings.checkHomebrew = false
        model.startSmartCare()
        try await waitUntil { model.smartCareStage == .results }
        guard case .failed = model.macScan.phases[.updates] else { return XCTFail("Expected disabled check") }
        model.smartCare.includeCleanup = false
        XCTAssertFalse(model.smartCareHasWork, "An earlier result is still actionable")
        model.runSmartCare()
        try await waitUntil { !model.updating && !model.commandLineLoading }
        XCTAssertTrue(model.updateQueue.isEmpty, "A previously checked package from a disabled source was queued")
    }

    private func removeFixture() async throws {
        model.scanCleanup(.junk)
        try await waitUntil { !model.junk.loading }
        XCTAssertEqual(model.junk.selection, [cache.path])
        model.cleanSelected(.junk)
        try await waitUntil { !model.cleaning }
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.path))
    }

    func testActivityRestoreExcludesCleanupAndDelaysQuit() async throws {
        try await removeFixture()
        model.putBackRecordedItem(originalPath: cache.path, trashPath: trash.path, name: "test")
        XCTAssertNotNil(model.activityRestoreTask)
        XCTAssertNotNil(model.operations.blocker(for: .cleanup), "Another change can start during restore")
        XCTAssertTrue(model.prepareForQuit {}, "Quit does not wait for a restore")
        try await waitUntil { model.activityRestoreTask == nil }
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
    }

    func testReusedTrashPathDoesNotRestoreUnrelatedFile() async throws {
        try await removeFixture()
        let event = try XCTUnwrap(model.cachedActivityEvents.first(where: { $0.restore != nil }))
        let target = try XCTUnwrap(event.restore)
        try FileManager.default.moveItem(at: trash, to: root.appendingPathComponent("moved-out"))
        try Data("unrelated".utf8).write(to: trash)
        model.putBackRecordedItem(originalPath: target.originalPath, trashPath: target.trashPath, name: event.title)
        try await waitUntil { model.activityRestoreTask == nil }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path), "An unrelated file was put at the original path")
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.path))
    }

    func testHistoryFailureKeepsRecoveryVisibleAfterRelaunch() async throws {
        // The transaction file is writable. Only the separate outcome log is unreadable.
        try Data("invalid".utf8).write(to: AppPaths.removalJournal)
        try await removeFixture()
        let recorded = RemovalTransactionJournal.load(from: AppPaths.removalTransactions)
        XCTAssertEqual(recorded.last?.targets.first?.trashPath, trash.path)
        let relaunched = AppModel()
        XCTAssertTrue(relaunched.cachedActivityEvents.contains { $0.restore?.trashPath == trash.path },
                      "Recorded Trash path is inaccessible through Activity after the history write failed")
    }

    func testSmartCareHonorsExplicitEmptySelections() async throws {
        model.settings.preselectRebuildableItems = false
        model.startSmartCare()
        try await waitUntil { model.smartCareStage == .results }
        XCTAssertTrue(model.recommendedCleanupItems.isEmpty)
        XCTAssertEqual(model.smartCareUpdates.count, 1)
        model.updateSelection = []
        XCTAssertFalse(model.smartCareHasWork)
        model.runSmartCare()
        XCTAssertTrue(model.updateQueue.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))
    }

    func testCommittedHistorySuppressesUnfinishedTransactionOnRelaunch() async throws {
        let transaction = RemovalTransaction(name: "Interrupted final write", items: [])
        try RemovalTransactionJournal.write(transaction, to: AppPaths.removalTransactions)
        var entry = RemovalJournalEntry(name: transaction.name, items: [])
        entry.id = transaction.id
        for _ in 0..<2 { try RemovalJournal.append(entry, to: AppPaths.removalJournal) }
        let relaunched = AppModel()
        XCTAssertTrue(relaunched.unfinishedRemovalTransactions.isEmpty)
        XCTAssertNil(relaunched.notice)
        XCTAssertEqual(RemovalJournal.load(from: AppPaths.removalJournal).count, 1)
    }

    func testCleanupHonorsDisabledPreselection() async throws {
        model.settings.preselectRebuildableItems = false
        model.scanAllCleanup()
        try await waitUntil { !model.junk.loading && !model.leftovers.loading }
        XCTAssertEqual(model.junk.report?.items.count, 1)
        XCTAssertTrue(model.junk.selection.isEmpty, "Main cleanup scan preselects items with the switch off")
    }

    func testQuickToolsStartsFreshAfterSmartCareFinishes() async throws {
        model.smartCare.phase = .finished
        XCTAssertTrue(model.performQuickTool(.scanMac))
        XCTAssertTrue(model.macScan.isRunning)
        XCTAssertEqual(model.smartCareStage, .scanning)
        try await waitUntil { !model.macScan.isRunning }
        XCTAssertEqual(model.smartCareStage, .results)
    }

    func testRedactedExportHidesDirectoryNamesContainingSpaces() async {
        let path = "/Users/fixture/Project Confidential/report.txt"
        let item = RemovalJournalEntry.Item(path: path, kind: "Files", outcome: "Removed", trashPath: nil, detail: "")
        let removal = RemovalJournalEntry(name: "Cleanup", items: [item])
        let events = ActivityTimeline.events(installs: [], removals: [removal], memory: [])
        XCTAssertTrue(ActivityTimeline.exportText(events, redactPaths: false).contains("Confidential"))
        XCTAssertFalse(ActivityTimeline.exportText(events, redactPaths: true).contains("Confidential"))
    }
}

extension ViperReviewTests {
    func testRejectedBatchDoesNotLookSuccessful() async throws {
        model.startSmartCare()
        try await waitUntil { model.smartCareStage == .results }
        model.smartCare.includeCleanup = false
        XCTAssertEqual(model.smartCareUpdates.count, 1)
        // This existing fixture file cannot be a directory for the package journal.
        AppEnvironment.current.supportDirectory = cache
        model.runSmartCare()
        try await waitUntil { !model.updating && !model.commandLineLoading }
        XCTAssertNotNil(model.notice)
        XCTAssertTrue(model.updateQueue.isEmpty)
        XCTAssertFalse(model.smartCareStage == .done && model.smartCareUpdateProblems == 0,
                       "The batch was refused, yet Smart Care finished without a recorded problem")
    }
}
