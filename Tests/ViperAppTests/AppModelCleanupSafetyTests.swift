import Foundation
import XCTest
@testable import Viper
@testable import ViperCore

@MainActor
final class AppModelCleanupSafetyTests: XCTestCase {
    private var root: URL!
    private var suite = ""

    override func setUp() async throws {
        suite = "viper-cleanup-model-" + UUID().uuidString
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var env = AppEnvironment(supportDirectory: root.appendingPathComponent("support"), cachesDirectory: root.appendingPathComponent("cache"), defaults: UserDefaults(suiteName: suite)!)
        env.systemIntegration = false
        env.homeDirectory = root.appendingPathComponent("Home")
        env.temporaryDirectory = root.appendingPathComponent("tmp")
        env.runningApplications = { [] }
        env.isKnownApplication = { _ in false }
        env.readApplications = { .init(applications: [], searchedFolders: [], unavailableFolders: []) }
        env.commandLineTools = { .init(packages: [], checks: []) }
        env.trash = { _ in XCTFail("Unexpected Trash request"); return nil }
        env.resetPermissions = { _ in XCTFail("Unexpected permission reset"); return .failure(.failed) }
        AppEnvironment.current = env
    }

    override func tearDown() async throws {
        AppEnvironment.current = .live
        try? FileManager.default.removeItem(at: root)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private func until(_ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(5)
        while !(await condition()) {
            if ContinuousClock.now > deadline { return false }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return true
    }

    private func makeLeftover() throws -> URL {
        let folder = AppEnvironment.current.homeDirectory.appendingPathComponent("Library/Caches/com.fixture.gone")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("Fixture".utf8).write(to: folder.appendingPathComponent("data"))
        return folder
    }

    func testIncompleteScanKeepsCandidatesEvenWithPreselectionEnabled() async throws {
        let folder = try makeLeftover()
        AppEnvironment.current.readApplications = { .init(applications: [], searchedFolders: [], unavailableFolders: ["/Applications"]) }
        let model = AppModel()
        model.settings.preselectRebuildableItems = true
        model.scanCleanup(.leftovers)
        let ended = await until { model.cleanupTasks[.leftovers] == nil }
        XCTAssertTrue(ended)
        let report = try XCTUnwrap(model.leftovers.report)
        XCTAssertTrue(report.inventoryIncomplete)
        XCTAssertEqual(report.unavailable, ["/Applications"])
        XCTAssertTrue(report.items.isEmpty)
        XCTAssertEqual(report.kept.map { StorageScanner.canonicalPath(of: $0.url) }, [StorageScanner.canonicalPath(of: folder)])
        XCTAssertTrue(model.leftovers.selection.isEmpty)
    }

    func testFailedOrIncompleteInventoryAtExecutionNeverMovesAFile() async throws {
        let folder = try makeLeftover()
        for failRead in [true, false] {
            AppEnvironment.current.readApplications = { .init(applications: [], searchedFolders: [], unavailableFolders: []) }
            let model = AppModel()
            model.settings.allowReviewedChanges = true
            model.scanCleanup(.leftovers)
            let scanned = await until { model.cleanupTasks[.leftovers] == nil }
            XCTAssertTrue(scanned)
            let item = try XCTUnwrap(model.leftovers.report?.items.first)
            model.setCleanupItems(.leftovers, [item], selected: true)
            AppEnvironment.current.readApplications = {
                if failRead { throw CocoaError(.fileReadNoPermission) }
                return .init(applications: [], searchedFolders: [], unavailableFolders: ["/Applications"])
            }
            model.cleanSelected(.leftovers)
            let ended = await until { !model.cleaning }
            XCTAssertTrue(ended)
            XCTAssertEqual(model.leftovers.outcomes.count, 1)
            XCTAssertFalse(model.leftovers.outcomes[0].result.succeeded)
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        }
    }

    func testCompleteInventoryStillAllowsReviewedFixtureCleanup() async throws {
        let folder = try makeLeftover()
        let destination = root.appendingPathComponent("FixtureTrash")
        AppEnvironment.current.trash = { url in
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
        let model = AppModel()
        model.settings.allowReviewedChanges = true
        model.scanCleanup(.leftovers)
        let scanned = await until { model.cleanupTasks[.leftovers] == nil }
        XCTAssertTrue(scanned)
        XCTAssertTrue(model.leftovers.selection.isEmpty, "Default setting must not select candidates")
        let item = try XCTUnwrap(model.leftovers.report?.items.first)
        model.setCleanupItems(.leftovers, [item], selected: true)
        model.cleanSelected(.leftovers)
        let ended = await until { !model.cleaning }
        XCTAssertTrue(ended)
        XCTAssertEqual(model.leftovers.outcomes.count, 1)
        XCTAssertTrue(model.leftovers.outcomes[0].result.succeeded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
    }

    private var fixtureApp: InstalledApplication {
        .init(name: "Fixture", bundleIdentifier: "com.fixture.app", version: "1", url: root.appendingPathComponent("Fixture.app"), isSystem: false, isAppStore: false)
    }

    private actor ResetGate {
        var calls: [String] = []
        private var continuation: CheckedContinuation<Result<Void, CommandError>, Never>?
        func reset(_ identifier: String) async -> Result<Void, CommandError> {
            calls.append(identifier)
            return await withCheckedContinuation { continuation = $0 }
        }
        func finish(_ result: Result<Void, CommandError>) { continuation?.resume(returning: result); continuation = nil }
    }

    func testPermissionResetDeduplicatesBlocksMutationsAndDelaysQuit() async {
        let gate = ResetGate()
        AppEnvironment.current.resetPermissions = { await gate.reset($0) }
        let model = AppModel()
        model.settings.allowReviewedChanges = true
        model.resetPermissions(for: fixtureApp)
        XCTAssertTrue(model.resettingPermissions)
        XCTAssertEqual(model.activityLabel, "RESETTING PERMISSIONS")
        XCTAssertTrue(model.maintenanceBusy)
        model.resetPermissions(for: fixtureApp)
        XCTAssertNotNil(model.operations.blocker(for: .update))
        XCTAssertNotNil(model.operations.blocker(for: .cleanup))
        let started = await until { await gate.calls.count == 1 }
        XCTAssertTrue(started)
        var replied = false
        XCTAssertTrue(model.prepareForQuit { replied = true })
        XCTAssertFalse(replied)
        await gate.finish(.success(()))
        let ended = await until { replied && model.permissionResetTask == nil }
        XCTAssertTrue(ended)
        XCTAssertFalse(model.resettingPermissions)
        let calls = await gate.calls
        XCTAssertEqual(calls, ["com.fixture.app"])
        XCTAssertTrue(model.notice?.contains("were reset") == true)
    }

    func testFailedPermissionResetAlwaysReleasesOperation() async {
        AppEnvironment.current.resetPermissions = { _ in .failure(.failed) }
        let model = AppModel()
        model.settings.allowReviewedChanges = true
        model.resetPermissions(for: fixtureApp)
        let ended = await until { model.permissionResetTask == nil }
        XCTAssertTrue(ended)
        XCTAssertFalse(model.resettingPermissions)
        XCTAssertNil(model.operations.blocker(for: .cleanup))
        XCTAssertTrue(model.notice?.contains("didn’t reset") == true)
    }

    func testPermissionResetRespectsReadOnlyBusyAndLastMomentSafetySwitch() async {
        let model = AppModel()
        model.resetPermissions(for: fixtureApp)
        XCTAssertNil(model.permissionResetTask)
        XCTAssertTrue(model.notice?.contains("read-only") == true)
        model.settings.allowReviewedChanges = true
        XCTAssertTrue(model.startOperation(.cleanup))
        model.resetPermissions(for: fixtureApp)
        XCTAssertNil(model.permissionResetTask)
        model.endOperation(.cleanup)
        model.resetPermissions(for: fixtureApp)
        model.settings.allowReviewedChanges = false
        let ended = await until { model.permissionResetTask == nil }
        XCTAssertTrue(ended)
        XCTAssertFalse(model.resettingPermissions)
        XCTAssertTrue(model.notice?.contains("Nothing was changed") == true)
        XCTAssertTrue(model.notice?.contains("read-only") == true, "Concurrent notices should be joined rather than dropped")
    }

    func testPrivacyResetJournalsActivityAndQuarantinesCorruptJournalAtLaunch() async throws {
        AppEnvironment.current.resetPermissions = { _ in .success(()) }
        let model = AppModel()
        model.settings.allowReviewedChanges = true
        model.resetPermissions(for: fixtureApp)
        let ended = await until { model.permissionResetTask == nil }
        XCTAssertTrue(ended)

        let journal = PrivacyJournal.load(from: AppPaths.privacyJournal)
        XCTAssertEqual(journal.count, 1)
        XCTAssertEqual(journal.first?.bundleIdentifier, "com.fixture.app")
        XCTAssertEqual(journal.first?.outcome, "Reset")
        XCTAssertTrue(model.cachedActivityEvents.contains { $0.kind == .privacy && $0.title == "Fixture" && $0.outcome == "Reset" })

        try Data("not-valid-json".utf8).write(to: AppPaths.privacyJournal)
        let reloaded = AppModel()
        XCTAssertFalse(reloaded.settings.preservedJournals.isEmpty)
        XCTAssertTrue(reloaded.refuseUntilJournalReviewed())
    }

    func testAppInventoryWithoutCLIDoesNotInvokePackageManagersAndCLILockBlocksMutations() async {
        AppEnvironment.current.commandLineTools = {
            XCTFail("Unexpected tool inventory request")
            return .init(packages: [], checks: [])
        }
        let model = AppModel()
        model.loadApplications(includeCommandLineTools: false)
        let appDone = await until { !model.inventoryLoading }
        XCTAssertTrue(appDone)

        XCTAssertTrue(model.startOperation(.commandLineInventory))
        XCTAssertTrue(model.commandLineLoading)
        XCTAssertNotNil(model.operations.blocker(for: .install))
        XCTAssertNotNil(model.operations.blocker(for: .update))
        XCTAssertNotNil(model.operations.blocker(for: .uninstall))
        model.endOperation(.commandLineInventory)
    }

    func testActivityPutBackRestoresOffMainThreadAndDismissingUnfinishedTransactionLogsHistory() async throws {
        let home = AppEnvironment.current.homeDirectory
        let original = home.appendingPathComponent("Documents/report.txt")
        let trashDir = root.appendingPathComponent("Trash")
        try FileManager.default.createDirectory(at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
        let trashed = trashDir.appendingPathComponent("report.txt")
        try Data("restorable".utf8).write(to: trashed)

        let item = RemovalItem(url: original, kind: .file, confidence: .exact, reason: "Test", warning: nil, size: 10, identity: nil,
                               parentPath: original.deletingLastPathComponent().path, action: .trash, isRequired: false)
        let recorder = try RemovalTransactionRecorder(name: "Interrupted cleanup", items: [item], url: AppPaths.removalTransactions)
        try await recorder.record(RemovalOutcome(item: item, result: .removed(trashURL: trashed)))

        let model = AppModel()
        model.settings.allowReviewedChanges = true
        XCTAssertEqual(model.unfinishedRemovalTransactions.count, 1)
        let unfinishedID = try XCTUnwrap(model.unfinishedRemovalTransactions.first?.id)

        model.putBackRecordedItem(originalPath: original.path, trashPath: trashed.path, name: "report.txt")
        let restored = await until { model.activityRestoreTask == nil && FileManager.default.fileExists(atPath: original.path) }
        XCTAssertTrue(restored)
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashed.path))
        XCTAssertTrue(model.cachedActivityEvents.contains { $0.outcome == "Put back" && $0.title == "report.txt" })

        model.dismissUnfinishedRemovalTransaction(unfinishedID)
        XCTAssertTrue(model.unfinishedRemovalTransactions.isEmpty)
        XCTAssertFalse(model.cachedActivityEvents.contains { $0.kind == .interrupted })

        let reloaded = AppModel()
        XCTAssertTrue(reloaded.unfinishedRemovalTransactions.isEmpty)
    }
}
