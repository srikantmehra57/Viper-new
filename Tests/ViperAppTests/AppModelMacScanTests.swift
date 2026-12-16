import Combine
import Foundation
import XCTest
@testable import Viper
@testable import ViperCore

private func macScanRemoval(_ path: String, _ bytes: Int64) -> RemovalItem {
    RemovalItem(url: URL(fileURLWithPath: path), kind: .caches, confidence: .exact, reason: "Rebuildable cache", warning: nil,
                size: bytes, identity: nil, parentPath: URL(fileURLWithPath: path).deletingLastPathComponent().path, action: .trash, isRequired: false)
}

@MainActor
final class AppModelMacScanTests: XCTestCase {
    private enum FixtureError: Error { case failed }
    private actor Calls {
        var storage = 0
        var junk = 0
        var leftovers = 0
        var updates = 0
        var system = 0
        var junkFails = false
        var systemHangs = false
        func add(_ name: String) {
            switch name {
            case "storage": storage += 1
            case "junk": junk += 1
            case "leftovers": leftovers += 1
            case "updates": updates += 1
            case "system": system += 1
            default: break
            }
        }
        func setJunkFails(_ value: Bool) { junkFails = value }
        func setSystemHangs(_ value: Bool) { systemHangs = value }
        func shouldFailJunk() -> Bool { junkFails }
        func shouldHangSystem() -> Bool { systemHangs }
        func counts() -> (storage: Int, junk: Int) { (storage, junk) }
    }

    private var root: URL!
    private var suite = ""
    private var calls = Calls()
    private var model: AppModel?

    override func setUp() async throws {
        suite = "viper-mac-scan-" + UUID().uuidString
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        calls = Calls()
        let calls = calls
        let folder = root!
        var env = AppEnvironment(supportDirectory: root.appendingPathComponent("support"), cachesDirectory: root.appendingPathComponent("cache"), defaults: UserDefaults(suiteName: suite)!)
        env.systemIntegration = false
        env.homeDirectory = folder
        env.temporaryDirectory = folder
        env.runningApplications = { [] }
        env.isKnownApplication = { _ in false }
        env.readApplications = { .init(applications: [], searchedFolders: [], unavailableFolders: []) }
        env.notCovered = { _ in [] }
        env.trash = { _ in throw CocoaError(.fileWriteUnknown) }
        env.resetPermissions = { _ in .failure(.failed) }
        env.upgrade = { _, _ in (.failed("Scan my Mac must not update packages"), "") }
        env.scanStorage = { _, _, _, _, _ in
            await calls.add("storage")
            let cache = StorageFile(url: URL(fileURLWithPath: "/fixture/cache"), logicalBytes: 1_000, allocatedBytes: 1_000, category: .other)
            let movie = StorageFile(url: URL(fileURLWithPath: "/fixture/movie"), logicalBytes: 5_000, allocatedBytes: 5_000, category: .video)
            return ScanResult(root: folder, completedAt: Date(), files: 2, logicalBytes: 6_000, allocatedBytes: 6_000, categories: [.other: 1_000, .video: 5_000],
                              largestFiles: [cache, movie], largestRootFiles: [], largestFolders: [], skippedLinks: 0, skippedCloudItems: 0,
                              duplicateHardLinks: 0, unreadableCount: 0, unreadableExamples: [], omittedVolumes: 0)
        }
        env.scanJunk = { _ in
            await calls.add("junk")
            if await calls.shouldFailJunk() { throw FixtureError.failed }
            return CleanupReport(items: [macScanRemoval("/fixture/cache", 1_000), macScanRemoval("/fixture/logs", 400)], kept: [], locations: [folder.path], unavailable: [], completedAt: Date())
        }
        env.scanLeftovers = { _, _, _, _, _, _ in
            await calls.add("leftovers")
            return CleanupReport(items: [macScanRemoval("/fixture/cache", 800)], kept: [], locations: [folder.path], unavailable: [], completedAt: Date())
        }
        env.checkUpdates = { _, _, _, _, _, _, events in
            await calls.add("updates")
            let brew = UpdateCheckTarget(source: .homebrew, identifier: "brew", name: "Homebrew")
            let update = AvailableUpdate(name: "Alpha", package: "alpha", installed: "1", available: "2", source: .homebrew, executable: nil, isCask: false, storeURL: nil)
            await events(.result(.init(check: .init(target: brew, detail: "Checked", succeeded: true), updates: [update])))
            await events(.sourceFinished(.homebrew))
            let store = UpdateCheckTarget(source: .appStore, identifier: "store", name: "App Store")
            let notice = AvailableUpdate(name: "Store", package: "com.example.store", installed: "1", available: "2", source: .appStore, executable: nil, isCask: false, storeURL: URL(string: "macappstore://itunes.apple.com/app/id1"))
            await events(.result(.init(check: .init(target: store, detail: "Catalog only", succeeded: true), catalogNotices: [notice])))
            await events(.sourceFinished(.appStore))
        }
        env.readSystem = {
            await calls.add("system")
            if await calls.shouldHangSystem() { try await Task.sleep(nanoseconds: 30_000_000_000) }
            return SystemSnapshot(hardware: .init(modelName: "Fixture Mac"), thermal: .critical)
        }
        AppEnvironment.current = env
        let model = AppModel()
        model.settings.preselectRebuildableItems = true
        model.settings.scanFolders = [folder.path]
        model.selectFolder(folder)
        self.model = model
    }

    override func tearDown() async throws {
        model?.cancelMacScan()
        model?.cancelWork()
        model = nil
        AppEnvironment.current = .live
        try? FileManager.default.removeItem(at: root)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    func testScanMyMacReviewsEveryCheckWithoutChangingAnything() async throws {
        let model = try XCTUnwrap(self.model)
        model.startMacScan()
        let settled = await until { model.macScanReview.everyCheckSettled }
        XCTAssertTrue(settled)
        XCTAssertEqual(model.page, .overview)
        XCTAssertEqual(model.macScanReview.reclaimableBytes, 1_400)
        XCTAssertEqual(model.macScanReview.overlapCount, 1)
        XCTAssertEqual(model.macScanReview.storageOnlyBytes, 5_000)
        XCTAssertEqual(model.macScanReview.confirmedUpdates, 1)
        XCTAssertEqual(model.macScanReview.catalogNotices, 1)
        XCTAssertEqual(model.macScanReview.systemConcerns.map(\.id), ["thermal"])
        XCTAssertTrue(model.macScanReview.everyCheckFinished)
        // Smart Care ticks the recommended, rebuildable items so Run is one click, but ticking changes nothing.
        XCTAssertEqual(model.junk.selection, ["/fixture/cache", "/fixture/logs"])
        XCTAssertEqual(model.leftovers.selection, ["/fixture/cache"])
        XCTAssertEqual(model.recommendedCleanupBytes, 1_400, "A path found by both junk and leftovers is counted once")
        XCTAssertEqual(model.smartCareStage, .results)
        XCTAssertTrue(model.storageSelection.isEmpty)
        XCTAssertTrue(model.updateQueue.isEmpty)
        XCTAssertFalse(model.settings.allowReviewedChanges)
        XCTAssertFalse(model.operations.isActive(.cleanup))
        XCTAssertFalse(model.operations.isActive(.update))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("support/removal-transactions.json").path))
        model.openMacScanReview(.leftovers)
        XCTAssertEqual(model.page, .leftovers)
        XCTAssertEqual(model.requestedCleanupTab, .leftovers)
        XCTAssertFalse(model.operations.isActive(.cleanup))
        let counts = await calls.counts()
        XCTAssertEqual(counts.storage, 1)
        XCTAssertEqual(counts.junk, 1)
    }

    func testSmartCareRunAsksOnceBeforeChangingAnything() async throws {
        let model = try XCTUnwrap(self.model)
        model.startSmartCare()
        let ready = await until { model.smartCareStage == .results }
        XCTAssertTrue(ready)
        XCTAssertTrue(model.smartCareHasWork)
        model.runSmartCare()
        XCTAssertTrue(model.showingChangeConsent)
        XCTAssertEqual(model.smartCareStage, .results)
        model.resolveChangeConsent(allowed: false)
        XCTAssertFalse(model.showingChangeConsent)
        XCTAssertFalse(model.settings.allowReviewedChanges)
        XCTAssertFalse(model.operations.isActive(.cleanup))
        XCTAssertEqual(model.smartCareStage, .results)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("support/removal-transactions.json").path))
    }

    func testSmartCareRunChainsCleanupAndStillRechecksEveryItem() async throws {
        let model = try XCTUnwrap(self.model)
        model.startSmartCare()
        let ready = await until { model.smartCareStage == .results }
        XCTAssertTrue(ready)
        model.runSmartCare()
        model.resolveChangeConsent(allowed: true)
        XCTAssertTrue(model.settings.allowReviewedChanges)
        let finished = await until { model.smartCareStage == .done }
        XCTAssertTrue(finished)
        // Fixture paths sit outside the folders Viper cleans, so the last-moment recheck leaves them alone.
        XCTAssertEqual(model.junk.outcomes.count, 2)
        XCTAssertTrue(model.junk.outcomes.allSatisfy { !$0.result.succeeded })
        XCTAssertTrue(model.leftovers.outcomes.isEmpty, "The leftover junk already covered is not cleaned twice")
        XCTAssertEqual(model.cleanedBytes, 0)
        XCTAssertEqual(model.cleanupSkippedCount, 2)
        XCTAssertFalse(model.operations.isActive(.cleanup))
        model.finishSmartCare()
        XCTAssertEqual(model.smartCareStage, .idle)
        XCTAssertNil(model.junk.report)
    }

    func testAFailedCheckDoesNotStopTheOthersAndCanBeRetriedAlone() async throws {
        await calls.setJunkFails(true)
        let model = try XCTUnwrap(self.model)
        model.startMacScan()
        let failed = await until { model.macScan.phases[.junk]?.isSettled == true && model.macScanReview.everyCheckSettled }
        XCTAssertTrue(failed)
        guard case .failed = model.macScan.phases[.junk] else { return XCTFail("Junk should fail on its own") }
        XCTAssertEqual(model.macScan.phases[.storage], .finished)
        XCTAssertEqual(model.macScan.phases[.updates], .finished)
        XCTAssertTrue(model.macScanReview.notes.contains { $0.check == .junk })
        XCTAssertEqual(model.macScanReview.items.map(\.path), ["/fixture/cache"])
        await calls.setJunkFails(false)
        model.retryMacScan(.junk)
        let retried = await until { model.macScan.phases[.junk] == .finished }
        XCTAssertTrue(retried)
        XCTAssertEqual(model.macScanReview.reclaimableBytes, 1_400)
        let counts = await calls.counts()
        XCTAssertEqual(counts.storage, 1)
        XCTAssertEqual(counts.junk, 2)
    }

    func testCancellingSystemLeavesTheOtherChecksIntact() async throws {
        await calls.setSystemHangs(true)
        let model = try XCTUnwrap(self.model)
        model.startMacScan()
        let running = await until { model.operations.isActive(.systemCheck) && model.macScan.phases[.updates] == .finished }
        XCTAssertTrue(running)
        model.cancelMacScan(.system)
        let settled = await until { model.macScanReview.everyCheckSettled && !model.operations.isActive(.systemCheck) }
        XCTAssertTrue(settled)
        guard case .cancelled = model.macScan.phases[.system] else { return XCTFail("Only the system check should cancel") }
        XCTAssertEqual(model.macScan.phases[.storage], .finished)
        XCTAssertEqual(model.macScan.phases[.junk], .finished)
        XCTAssertEqual(model.macScan.phases[.leftovers], .finished)
        XCTAssertEqual(model.macScan.phases[.updates], .finished)
        XCTAssertEqual(model.macScanReview.confirmedUpdates, 1)
        XCTAssertTrue(model.macScanReview.systemConcerns.isEmpty)
        XCTAssertTrue(model.macScanReview.notes.contains { $0.check == .system && $0.text.contains("cancelled") })
    }

    func testASecondPassDoesNotStartWhileTheFirstIsRunning() async throws {
        await calls.setSystemHangs(true)
        let model = try XCTUnwrap(self.model)
        model.startMacScan()
        model.startMacScan()
        XCTAssertTrue(model.notice?.contains("already running") == true)
        model.cancelMacScan()
        let settled = await until { model.macScanReview.everyCheckSettled }
        XCTAssertTrue(settled)
        let storageCalls = await calls.counts().storage
        XCTAssertEqual(storageCalls, 1)
    }

    func testABlockedStorageScanIsVisibleWhileTheOtherChecksFinish() async throws {
        let model = try XCTUnwrap(self.model)
        XCTAssertTrue(model.startOperation(.storageScan))
        model.startMacScan()
        let settled = await until {
            model.macScan.phases[.junk] == .finished && model.macScan.phases[.updates] == .finished && model.macScan.phases[.system] == .finished && model.macScan.phases[.leftovers] == .finished
        }
        XCTAssertTrue(settled)
        guard case .failed(let reason) = model.macScan.phases[.storage] else { return XCTFail("Storage should record that it could not start") }
        XCTAssertTrue(reason.contains("already running"))
        let storageCalls = await calls.counts().storage
        XCTAssertEqual(storageCalls, 0)
        XCTAssertEqual(model.macScanReview.confirmedUpdates, 1)
        model.endOperation(.storageScan)
    }

    func testSelectingAnotherFolderClearsMacScanStorageOnlyAndRemovesOrphanedFolder() async throws {
        let model = try XCTUnwrap(self.model)
        let other = root.appendingPathComponent("Other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        model.settings.scanFolders.append(other.path)

        model.startMacScan()
        let settled = await until { model.macScanReview.everyCheckSettled }
        XCTAssertTrue(settled)
        XCTAssertNotNil(model.macScan.storage)

        model.selectFolder(other)
        XCTAssertNil(model.macScan.storage)
        if case .cancelled(let reason)? = model.macScan.phases[.storage] {
            XCTAssertTrue(reason.contains("Other"))
        } else {
            XCTFail("Changing folder should mark MacScan storage stale")
        }
        XCTAssertEqual(model.macScan.phases[.junk], .finished)

        model.removeFolder(other.path, exclusion: false)
        XCTAssertEqual(StorageScanner.canonicalPath(of: model.selectedFolder), StorageScanner.canonicalPath(of: root))
        model.removeFolder(root.path, exclusion: false)
        XCTAssertTrue(model.settings.scanFolders.isEmpty)
        XCTAssertEqual(StorageScanner.canonicalPath(of: model.selectedFolder), StorageScanner.canonicalPath(of: AppEnvironment.current.homeDirectory))
        XCTAssertNotNil(model.scanMessage)
    }

    func testScanProgressPublishesToChildStoreWithoutInvalidatingAppModel() async throws {
        let model = try XCTUnwrap(self.model)
        var modelPublishes = 0
        var progressPublishes = 0
        let modelSub = model.objectWillChange.sink { _ in modelPublishes += 1 }
        let progressSub = model.scanProgress.objectWillChange.sink { _ in progressPublishes += 1 }

        model.progress = ScanProgress(files: 42, allocatedBytes: 1_024, currentFolder: root.path)
        model.catalogProgress = "Checked 3 of 10 packages…"
        model.scanProgress.duplicates = DuplicateProgress(phase: .hashing, filesSeen: 4, candidates: 4, hashed: 2, currentPath: root.path)
        XCTAssertEqual(model.progress?.files, 42)
        XCTAssertEqual(model.catalogProgress, "Checked 3 of 10 packages…")
        XCTAssertEqual(modelPublishes, 0)
        XCTAssertEqual(progressPublishes, 3)
        withExtendedLifetime((modelSub, progressSub)) {}
    }

    func testQuitCancelsRunningStorageScanAndMenuStatusCoversActiveStates() async throws {
        let model = try XCTUnwrap(self.model)
        XCTAssertEqual(model.menuStatusLabel, "Viper · Running, idle")
        XCTAssertTrue(model.startOperation(.duplicateScan))
        XCTAssertEqual(model.menuStatusLabel, "Viper · Finding duplicates")
        model.endOperation(.duplicateScan)
        XCTAssertTrue(model.startOperation(.appInventory))
        XCTAssertEqual(model.menuStatusLabel, "Viper · Reading installed apps")
        model.endOperation(.appInventory)

        AppEnvironment.current.scanStorage = { _, _, _, _, _ in
            while !Task.isCancelled { try await Task.sleep(nanoseconds: 20_000_000) }
            throw CancellationError()
        }
        model.startScan()
        XCTAssertTrue(model.scanning)
        XCTAssertEqual(model.menuStatusLabel, "Viper · Scanning storage")

        var replied = false
        XCTAssertTrue(model.prepareForQuit { replied = true })
        let settled = await until { replied && !model.scanning }
        XCTAssertTrue(settled)
    }

    private func until(_ condition: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return true
    }
}
