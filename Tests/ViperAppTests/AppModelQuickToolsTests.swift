import XCTest
@testable import Viper
@testable import ViperCore

/// Palette dispatch: navigation and read-only checks only, always through the existing fakes.
@MainActor
final class AppModelQuickToolsTests: XCTestCase {
    /// Order-independent open/closed signal for fakes that must block mid-call.
    private actor Gate {
        private var open = false
        func resume() { open = true }
        func wait() async {
            while !open { await Task.yield() }
        }
    }
    /// Traces which provider a palette action actually called.
    private actor Calls {
        private(set) var values: [String] = []
        func record(_ value: String) { values.append(value) }
        func count(_ value: String) -> Int { values.filter { $0 == value }.count }
    }

    private var suite: String!
    private var base: URL!
    private var support: URL!
    /// Gates a test opened; teardown releases them so no model task outlives the environment.
    private var gates: [Gate] = []

    override func setUp() async throws {
        try await super.setUp()
        suite = "viper-tests-\(UUID().uuidString)"
        base = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        support = base.appendingPathComponent("support", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        var env = AppEnvironment(supportDirectory: support, cachesDirectory: base.appendingPathComponent("caches"), defaults: UserDefaults(suiteName: suite)!)
        env.systemIntegration = false
        env.homeDirectory = base.appendingPathComponent("Home", isDirectory: true)
        env.runningApplications = { [] }
        env.readApplications = { AppInventoryResult(applications: [], searchedFolders: [], unavailableFolders: []) }
        env.commandLineTools = { CommandLineInventoryResult(packages: [], checks: []) }
        env.checkUpdates = { _, _, _, _, _, _, _ in XCTFail("checkUpdates was not expected") }
        env.upgrade = { _, _ in XCTFail("upgrade was not expected"); return (.failed("unexpected"), "") }
        env.scanStorage = { _, _, _, _, _ in XCTFail("scanStorage was not expected"); throw CancellationError() }
        env.scanJunk = { _ in XCTFail("scanJunk was not expected"); throw CancellationError() }
        env.scanLeftovers = { _, _, _, _, _, _ in XCTFail("scanLeftovers was not expected"); throw CancellationError() }
        env.readSystem = { XCTFail("readSystem was not expected"); throw CancellationError() }
        env.readStartupItems = { XCTFail("readStartupItems was not expected"); throw CancellationError() }
        env.trash = { _ in XCTFail("trash was not expected"); throw CancellationError() }
        env.trashApplication = { _ in XCTFail("trashApplication was not expected"); throw CancellationError() }
        env.uninstallPackage = { _ in XCTFail("uninstallPackage was not expected"); return .failed("unexpected") }
        env.resetPermissions = { _ in XCTFail("resetPermissions was not expected"); return .failure(.failed) }
        AppEnvironment.current = env
    }

    override func tearDown() async throws {
        for gate in gates { await gate.resume() }
        AppEnvironment.current = .live
        try? FileManager.default.removeItem(at: base)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    nonisolated private func scanResult(root: URL) -> ScanResult {
        ScanResult(root: root, completedAt: Date(), files: 1, logicalBytes: 10, allocatedBytes: 10, categories: [:],
                   largestFiles: [], largestRootFiles: [], largestFolders: [], skippedLinks: 0, skippedCloudItems: 0,
                   duplicateHardLinks: 0, unreadableCount: 0, unreadableExamples: [], omittedVolumes: 0)
    }

    nonisolated private var emptyReport: CleanupReport { CleanupReport(items: [], kept: [], locations: [], unavailable: [], completedAt: Date()) }

    private func expectEventually(_ file: StaticString = #filePath, _ line: UInt = #line, _ condition: @escaping @MainActor () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("Timed out waiting for condition", file: file, line: line)
    }

    // MARK: Navigation

    func testOpenActionsNavigateAndChangeNothingElse() async {
        let model = AppModel()
        // Every provider/mutation fake is XCTFail in setUp: any call an Open makes fails here.
        let folder = base.appendingPathComponent("Home", isDirectory: true)
        model.settings.scanFolders = [folder.path]
        model.selectedFolder = folder
        model.scanSummary = .init(root: folder.path, completedAt: Date().addingTimeInterval(-3600), files: 5, logicalBytes: 5, allocatedBytes: 5, categories: [:], largestFolders: [], hasLimitedCoverage: false)
        model.updateReport = UpdateReport(updates: [], sources: [], checkedAt: Date().addingTimeInterval(-600))
        model.storageSelection = ["keep-me"]
        model.updateQueue.append(UpdateQueueItem(update: update("held"), upgrade: PackageUpgrade(update("held"))!))

        model.showingQuickTools = true
        for tool in QuickTool.allCases where tool.isOpenAction {
            XCTAssertTrue(model.performQuickTool(tool), tool.id)
            // An accepted Open owns dismissing the palette before it navigates.
            XCTAssertFalse(model.showingQuickTools, tool.id)
            model.showingQuickTools = true
        }
        model.showingQuickTools = false
        XCTAssertEqual(model.page, .settings)
        XCTAssertTrue(model.performQuickTool(.junk))
        XCTAssertEqual(model.page, .leftovers)
        XCTAssertEqual(model.requestedCleanupTab, .junk)
        XCTAssertTrue(model.performQuickTool(.leftovers))
        XCTAssertEqual(model.requestedCleanupTab, .leftovers)

        // Nothing else moved: report time, scan state, selections, queue, safety.
        XCTAssertEqual(model.updateReport?.checkedAt.timeIntervalSinceNow ?? -600, -600, accuracy: 1)
        XCTAssertEqual(model.storageSelection, ["keep-me"])
        XCTAssertEqual(model.updateQueue.count, 1)
        XCTAssertFalse(model.settings.allowReviewedChanges)
        XCTAssertFalse(model.checkingUpdates || model.scanning || model.readingSystem || model.macScan.isRunning)
        XCTAssertFalse(model.junk.loading || model.leftovers.loading)
    }

    func testPinPersistsAcrossModels() {
        let model = AppModel()
        XCTAssertTrue(model.pinnedQuickTools.isEmpty)
        model.toggleQuickToolPin(.storage)
        model.toggleQuickToolPin(.checkUpdates)
        XCTAssertEqual(model.pinnedQuickTools, [.storage, .checkUpdates])
        let reloaded = AppModel()
        XCTAssertEqual(reloaded.pinnedQuickTools, [.storage, .checkUpdates])
        XCTAssertEqual(reloaded.matchingQuickTools("").map(\.id).prefix(2).sorted(), ["open.storage", "check.updates"].sorted())
        reloaded.toggleQuickToolPin(.storage)
        XCTAssertEqual(AppModel().pinnedQuickTools, [.checkUpdates])
    }

    // MARK: Availability mirroring the pages

    func testCheckUpdatesBlockedByUpdateAndDisabledSources() async {
        let model = AppModel()
        model.settings.checkHomebrew = false
        model.settings.checkNpm = false
        model.settings.checkAppStore = false
        model.settings.checkAppUpdaters = false
        model.showingQuickTools = true
        XCTAssertFalse(model.performQuickTool(.checkUpdates))
        // A refused tool leaves the palette up, page unchanged, with the same notice.
        XCTAssertTrue(model.showingQuickTools)
        XCTAssertEqual(model.notice, "Enable at least one update source in Settings.")
        model.notice = nil
        model.settings.checkHomebrew = true

        // An update in progress blocks a fresh check exactly like the Updates page.
        let gate = Gate()
        gates.append(gate)
        AppEnvironment.current.upgrade = { _, _ in
            await gate.wait()
            return (.updated("2.0"), "fixture")
        }
        model.settings.allowReviewedChanges = true
        model.applyUpdates([update("one")])
        await expectEventually { model.updating }
        XCTAssertFalse(model.performQuickTool(.checkUpdates))
        XCTAssertTrue(model.showingQuickTools)
        XCTAssertEqual(model.page, .overview)
        model.showingQuickTools = false
        await gate.resume()
        await expectEventually { !model.updating }
    }

    func testFolderScanMirrorsStartScanGuards() async {
        let model = AppModel()
        let home = base.appendingPathComponent("Home", isDirectory: true)
        // Unsaved folder: same reason the Storage page reports.
        model.selectedFolder = home
        XCTAssertFalse(model.performQuickTool(.scanFolder))
        XCTAssertTrue(model.notice?.contains("Choose a folder") ?? false)
        // Excluded folder: same reason.
        model.notice = nil
        model.settings.scanFolders = [home.path]
        model.settings.excludedFolders = [home.path]
        XCTAssertFalse(model.performQuickTool(.scanFolder))
        XCTAssertTrue(model.notice?.contains("excluded") ?? false)
        model.settings.excludedFolders = []
        // A running storage scan blocks it.
        let gate = Gate()
        gates.append(gate)
        AppEnvironment.current.scanStorage = { _, _, _, _, _ in await gate.wait(); throw CancellationError() }
        model.startScan()
        await expectEventually { model.scanning }
        XCTAssertFalse(model.performQuickTool(.scanFolder))
        XCTAssertTrue(model.notice?.contains("Wait for") ?? false)
        await gate.resume()
        await expectEventually { !model.scanning }
    }

    // MARK: Allowed actions take their normal read route

    func testFolderScanRunsTheStorageScanner() async {
        let model = AppModel()
        let home = base.appendingPathComponent("Home", isDirectory: true)
        model.settings.scanFolders = [home.path]
        model.selectedFolder = home
        let calls = Calls()
        AppEnvironment.current.scanStorage = { root, _, _, _, _ in
            await calls.record("scan:\(root.path)")
            return self.scanResult(root: root)
        }
        model.showingQuickTools = true
        XCTAssertTrue(model.performQuickTool(.scanFolder))
        XCTAssertFalse(model.showingQuickTools)
        XCTAssertEqual(model.page, .storage)
        await expectEventually { model.scan != nil }
        await expectEventually { !model.scanning }
        let traced = await calls.values
        XCTAssertEqual(traced, ["scan:\(home.path)"])
    }

    func testCleanupScansUseTheirFakes() async {
        let model = AppModel()
        let calls = Calls()
        AppEnvironment.current.scanJunk = { _ in await calls.record("scan:junk"); return self.emptyReport }
        AppEnvironment.current.scanLeftovers = { _, _, _, _, _, _ in await calls.record("scan:leftovers"); return self.emptyReport }
        XCTAssertTrue(model.performQuickTool(.scanJunk))
        XCTAssertEqual(model.page, .leftovers)
        XCTAssertEqual(model.requestedCleanupTab, .junk)
        await expectEventually { model.junk.report != nil }
        // While it runs the tool reports the same "already scanning" the page would.
        let gate = Gate()
        gates.append(gate)
        AppEnvironment.current.scanLeftovers = { _, _, _, _, _, _ in await gate.wait(); return self.emptyReport }
        model.scanCleanup(.leftovers)
        await expectEventually { model.leftovers.loading }
        XCTAssertFalse(model.performQuickTool(.scanLeftovers))
        await gate.resume()
        await expectEventually { !model.leftovers.loading }
        AppEnvironment.current.scanLeftovers = { _, _, _, _, _, _ in await calls.record("scan:leftovers"); return self.emptyReport }
        XCTAssertTrue(model.performQuickTool(.scanLeftovers))
        XCTAssertEqual(model.requestedCleanupTab, .leftovers)
        await expectEventually { !model.leftovers.loading }
        await expectEventually { model.leftovers.report != nil }
        let traced = await calls.values
        XCTAssertEqual(traced, ["scan:junk", "scan:leftovers"])
    }

    func testSystemRefreshReadsOnceAndReportsBusy() async {
        let model = AppModel()
        let calls = Calls()
        AppEnvironment.current.readSystem = { await calls.record("system"); return SystemSnapshot() }
        XCTAssertTrue(model.performQuickTool(.refreshSystem))
        XCTAssertEqual(model.page, .system)
        await expectEventually { model.systemState.snapshot != nil }
        await expectEventually { !model.readingSystem }
        let systemReads = await calls.count("system")
        XCTAssertEqual(systemReads, 1)
        // A second system check reports the same running reason the page does.
        let gate = Gate()
        gates.append(gate)
        AppEnvironment.current.readSystem = { await gate.wait(); return SystemSnapshot() }
        model.refreshSystem()
        await expectEventually { model.readingSystem }
        XCTAssertFalse(model.performQuickTool(.refreshSystem))
        XCTAssertTrue(model.quickToolUnavailableReason(.refreshSystem)?.contains("already running") ?? false)
        await gate.resume()
        await expectEventually { !model.readingSystem }
    }

    func testMacScanRunsAndCannotDuplicate() async {
        let model = AppModel()
        let home = base.appendingPathComponent("Home", isDirectory: true)
        model.settings.scanFolders = [home.path]
        model.selectedFolder = home
        let gate = Gate()
        gates.append(gate)
        let calls = Calls()
        AppEnvironment.current.scanStorage = { root, _, _, _, _ in await gate.wait(); await calls.record("scan:\(root.path)"); return self.scanResult(root: root) }
        AppEnvironment.current.scanJunk = { _ in await calls.record("scan:junk"); return self.emptyReport }
        AppEnvironment.current.scanLeftovers = { _, _, _, _, _, _ in await calls.record("scan:leftovers"); return self.emptyReport }
        AppEnvironment.current.readSystem = { await calls.record("system"); return SystemSnapshot() }
        AppEnvironment.current.checkUpdates = { _, _, _, _, _, _, emit in await calls.record("check"); await emit(.sourceFinished(.homebrew)) }
        XCTAssertTrue(model.performQuickTool(.scanMac))
        await expectEventually { model.macScan.isRunning }
        XCTAssertFalse(model.performQuickTool(.scanMac))
        await gate.resume()
        await expectEventually { !model.macScan.isRunning }
        let traced = await calls.values
        XCTAssertEqual(traced.sorted(), ["check", "scan:\(home.path)", "scan:junk", "scan:leftovers", "system"].sorted())
    }

    func testReadOnlyModeStillAllowsChecks() async {
        let model = AppModel()
        model.settings.allowReviewedChanges = false
        let calls = Calls()
        AppEnvironment.current.checkUpdates = { _, _, _, _, _, _, emit in
            await calls.record("check")
            await emit(.sourceFinished(.homebrew))
        }
        model.showingQuickTools = true
        XCTAssertTrue(model.performQuickTool(.checkUpdates))
        XCTAssertFalse(model.showingQuickTools)
        XCTAssertEqual(model.page, .updates)
        await expectEventually { !model.checkingUpdates }
        let checks = await calls.count("check")
        XCTAssertEqual(checks, 1)
        XCTAssertFalse(model.settings.allowReviewedChanges)
    }

    private func update(_ package: String) -> AvailableUpdate {
        AvailableUpdate(name: package, package: package, installed: "1.0", available: "2.0",
                        source: .homebrew, executable: support.appendingPathComponent("bin/brew"), isCask: false, storeURL: nil)
    }
}
