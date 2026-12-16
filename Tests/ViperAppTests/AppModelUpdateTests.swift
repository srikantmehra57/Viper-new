import XCTest
@testable import Viper
@testable import ViperCore

/// AppModel-level tests: every external call goes through AppEnvironment fakes, files live in temp dirs,
/// and defaults use a throwaway suite — nothing touches real package managers, network, or user data.
@MainActor
final class AppModelUpdateTests: XCTestCase {
    /// Mutable cells that can cross @Sendable closure boundaries in fakes.
    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }
    private final class Gate: @unchecked Sendable {
        var continuation: CheckedContinuation<Void, Never>?
        func resume() { continuation?.resume() }
    }

    private var suite: String!
    private var base: URL!
    private var support: URL!
    private var caches: URL!

    override func setUp() async throws {
        try await super.setUp()
        suite = "viper-tests-\(UUID().uuidString)"
        base = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        support = base.appendingPathComponent("support", isDirectory: true)
        caches = base.appendingPathComponent("caches", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        var env = AppEnvironment(supportDirectory: support, cachesDirectory: caches, defaults: UserDefaults(suiteName: suite)!)
        env.systemIntegration = false
        env.runningApplications = { [] }
        env.readApplications = { AppInventoryResult(applications: [], searchedFolders: [], unavailableFolders: []) }
        env.commandLineTools = { CommandLineInventoryResult(packages: [], checks: []) }
        env.checkUpdates = { _, _, _, _, _, _, _ in XCTFail("checkUpdates was not expected") }
        env.upgrade = { _, _ in XCTFail("upgrade was not expected"); return (.failed("unexpected"), "") }
        env.verifyRecovery = { _, _ in XCTFail("verifyRecovery was not expected"); return .unknown("not faked") }
        AppEnvironment.current = env
    }

    override func tearDown() async throws {
        AppEnvironment.current = .live
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: support.path)
        try? FileManager.default.removeItem(at: base)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    // MARK: helpers

    private var brew: URL { support.appendingPathComponent("opt/homebrew/bin/brew") }

    private func update(_ package: String, installed: String = "1.0", available: String = "2.0") -> AvailableUpdate {
        AvailableUpdate(name: package.capitalized, package: package, installed: installed, available: available,
                        source: .homebrew, executable: brew, isCask: false, storeURL: nil)
    }

    private func appStoreNotice(_ package: String = "com.example.app") -> AvailableUpdate {
        AvailableUpdate(name: "Store App", package: package, installed: "1.0", available: "2.0",
                        source: .appStore, executable: nil, isCask: false, storeURL: URL(string: "macappstore://example"))
    }

    private func until(_ condition: @MainActor () -> Bool, timeout seconds: Double = 5) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return true
    }

    private func expectEventually(_ condition: @MainActor () -> Bool, _ message: String = "timed out waiting", file: StaticString = #filePath, line: UInt = #line) async {
        let met = await until(condition)
        XCTAssertTrue(met, message, file: file, line: line)
    }

    private func installJournal() -> [InstallJournalEntry] { InstallJournal.load(from: AppPaths.installJournal) }
    private func operations() -> [PackageOperation] { PackageOperationJournal.load(from: AppPaths.packageOperations) }

    // MARK: tests

    func testUpdateAllRunsOnlyEligiblePackagesAndJournalsEachStep() async {
        let model = AppModel()
        model.settings.allowReviewedChanges = true
        let ignored = update("ignored")
        model.settings.ignoredUpdates = [ignored.ignoreKey]
        let first = update("alpha")
        let second = update("beta")
        model.updateReport = UpdateReport(updates: [first, second, ignored], sources: [], checkedAt: Date(),
                                        notCovered: [], catalogNotices: [appStoreNotice()])

        let calls = Box<[String]>([])
        let operationsURL = AppPaths.packageOperations
        AppEnvironment.current.upgrade = { upgrade, _ in
            calls.value.append(upgrade.package)
            // Write-ahead: this item is already .started on disk before the package manager runs.
            XCTAssertTrue(PackageOperationJournal.load(from: operationsURL).flatMap(\.items)
                .contains { $0.request.package == upgrade.package && $0.state == .started })
            return (.updated(upgrade.toVersion), "")
        }

        // What the Updates page's "Update all" sends: eligible, non-ignored, not finished.
        let eligible = (model.updateReport?.updates ?? []).filter { update in
            !model.isIgnored(update) && PackageUpgrade(update) != nil
        }
        model.applyUpdates(eligible)

        await expectEventually { !model.updating && model.updateQueue.allSatisfy { $0.state.isFinished } }
        XCTAssertEqual(calls.value, ["alpha", "beta"])
        XCTAssertTrue(model.updateQueue.allSatisfy { if case .updated = $0.state { return true }; return false })
        let journal = installJournal().filter { $0.outcome == "Updated" }
        XCTAssertEqual(journal.count, 2)
        XCTAssertEqual(Set(journal.map(\.package)), ["alpha", "beta"])
        XCTAssertTrue(operations().allSatisfy(\.isSettled))
    }

    func testReadOnlyModeQueuesNothing() async {
        let model = AppModel()
        model.applyUpdates([update("alpha")])
        XCTAssertTrue(model.updateQueue.isEmpty)
        XCTAssertTrue(model.notice?.contains("read-only") ?? false)
        XCTAssertFalse(model.updating)
    }

    func testUnwritableSupportDirectoryQueuesNothing() async {
        let model = AppModel()
        model.settings.allowReviewedChanges = true
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: support.path)
        model.applyUpdates([update("alpha")])
        XCTAssertTrue(model.updateQueue.isEmpty)
        XCTAssertNotNil(model.notice)
        XCTAssertFalse(model.updating)
    }

    func testJournalFailureMidQueueCancelsRemaining() async {
        let model = AppModel()
        model.settings.allowReviewedChanges = true
        let calls = Box<[String]>([])
        let supportPath = support.path
        AppEnvironment.current.upgrade = { upgrade, _ in
            calls.value.append(upgrade.package)
            // Simulate the journal becoming unwritable after the first upgrade starts.
            try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: supportPath)
            return (.updated(upgrade.toVersion), "")
        }
        model.applyUpdates([update("alpha"), update("beta"), update("gamma")])

        await expectEventually { !model.updating }
        XCTAssertEqual(calls.value, ["alpha"])
        XCTAssertTrue(model.updateQueue.allSatisfy(\.state.isFinished))
        if case .cancelled = model.updateQueue[1].state {} else { XCTFail("second item should be cancelled") }
        if case .cancelled = model.updateQueue[2].state {} else { XCTFail("third item should be cancelled") }
        XCTAssertNotNil(model.notice)
    }

    func testOfflineCheckKeepsResultsAndRetriesFailedTargets() async {
        let model = AppModel()
        let brewTarget = UpdateCheckTarget(source: .homebrew, identifier: brew.path, name: "Homebrew")
        let apps = [UpdateCheckTarget(source: .appStore, identifier: "/Applications/One.app", name: "One · App Store"),
                    UpdateCheckTarget(source: .appStore, identifier: "/Applications/Two.app", name: "Two · App Store")]
        let retryReceived = Box<Set<UpdateCheckTarget>?>(nil)
        let brewUpdate = update("alpha")
        AppEnvironment.current.checkUpdates = { _, _, _, _, _, retrying, emit in
            if let retrying {
                retryReceived.value = retrying
                for target in apps {
                    await emit(.result(UpdateCheckBatch(check: .init(target: target, detail: "No update.", succeeded: true))))
                }
                await emit(.sourceFinished(.appStore))
            } else {
                await emit(.result(UpdateCheckBatch(check: .init(target: brewTarget, detail: "1 update", succeeded: true),
                                                    updates: [brewUpdate])))
                await emit(.sourceFinished(.homebrew))
                for target in apps {
                    await emit(.result(UpdateCheckBatch(check: .init(target: target, detail: "Couldn’t match or reach this app in Apple’s catalog. Its update status is unknown.", succeeded: false))))
                }
                await emit(.sourceFinished(.appStore))
            }
        }
        model.checkUpdates()
        await expectEventually { !model.checkingUpdates }
        XCTAssertEqual(model.updateReport?.updates.map(\.package), ["alpha"])
        XCTAssertEqual(model.retryableUpdateTargets, Set(apps))
        XCTAssertEqual(model.updateReport?.sources.count, 3)
        XCTAssertNotNil(model.updateSummary)
        XCTAssertTrue(FileManager.default.fileExists(atPath: AppPaths.updateSummary.path))

        model.retryFailedUpdateChecks()
        await expectEventually { !model.checkingUpdates && model.updateReport?.failedTargets.isEmpty == true }
        XCTAssertEqual(retryReceived.value, Set(apps))
        XCTAssertEqual(model.updateReport?.updates.map(\.package), ["alpha"])
        XCTAssertEqual(model.updateReport?.sources.count, 3)
    }

    func testCancelledCheckKeepsPartialResultsWithoutSummary() async {
        let model = AppModel()
        let brewTarget = UpdateCheckTarget(source: .homebrew, identifier: brew.path, name: "Homebrew")
        let brewUpdate = update("alpha")
        AppEnvironment.current.checkUpdates = { _, _, _, _, _, _, emit in
            await emit(.result(UpdateCheckBatch(check: .init(target: brewTarget, detail: "1 update", succeeded: true),
                                                updates: [brewUpdate])))
            await emit(.sourceFinished(.homebrew))
            try await Task.sleep(nanoseconds: 60_000_000_000)
        }
        model.checkUpdates()
        await expectEventually { model.updateReport?.updates.count == 1 }
        model.cancelUpdateCheck()
        await expectEventually { !model.checkingUpdates }
        XCTAssertEqual(model.updateReport?.updates.map(\.package), ["alpha"])
        XCTAssertTrue(model.updateMessage?.contains("Partial results") ?? false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: AppPaths.updateSummary.path))
    }

    func testInterruptedUpdateOperationIsVerifiedAndDismissed() async {
        let started = update("alpha")
        let pending = update("beta")
        var startedItem = PackageOperation.Item(update: started)!
        startedItem.state = .started
        startedItem.startedAt = Date()
        let operation = PackageOperation(kind: .update, items: [startedItem, PackageOperation.Item(update: pending)!],
                                         createdAt: Date().addingTimeInterval(-60))
        try? PackageOperationJournal.write(operation, to: AppPaths.packageOperations)

        AppEnvironment.current.verifyRecovery = { _, item in
            item.id == started.id ? .completed("2.0") : .notCompleted("1.0")
        }
        let model = AppModel()
        XCTAssertEqual(model.interruptedOperations.count, 1)
        XCTAssertTrue(model.notice?.contains("didn’t finish") ?? false)
        await expectEventually { model.recoveryStatuses.count == 2 }
        XCTAssertTrue(model.isInterruptedUpdate(pending))
        XCTAssertFalse(model.isInterruptedUpdate(started))

        model.dismissInterruptedOperation(operation.id)
        XCTAssertTrue(model.interruptedOperations.isEmpty)
        let interrupted = installJournal().filter { $0.outcome == "Interrupted" }
        XCTAssertEqual(interrupted.count, 2)
        XCTAssertTrue(interrupted.contains { $0.detail.contains("now on 2.0") })
        XCTAssertTrue(interrupted.contains { $0.detail.contains("not completed") })
        XCTAssertTrue(operations().first?.acknowledged ?? false)

        let reloaded = AppModel()
        XCTAssertTrue(reloaded.interruptedOperations.isEmpty)
    }

    func testQuitDuringUpdatesWaitsForTheRunningItem() async {
        let model = AppModel()
        model.settings.allowReviewedChanges = true
        let gate = Gate()
        let calls = Box<[String]>([])
        AppEnvironment.current.upgrade = { upgrade, _ in
            calls.value.append(upgrade.package)
            await withCheckedContinuation { gate.continuation = $0 }
            return (.updated(upgrade.toVersion), "")
        }
        model.applyUpdates([update("alpha"), update("beta")])
        await expectEventually { model.updateQueue.contains { $0.state == .updating } && gate.continuation != nil }

        let replies = Box(0)
        XCTAssertTrue(model.prepareForQuit { replies.value += 1 })
        XCTAssertEqual(replies.value, 0)
        if case .cancelled = model.updateQueue[1].state {} else { XCTFail("waiting item should be cancelled") }

        gate.resume()
        await expectEventually { replies.value == 1 }
        XCTAssertEqual(calls.value, ["alpha"])
        XCTAssertFalse(model.updating)
    }

    /// A retried target's empty result must retire that target's earlier offer, not just add new ones.
    func testRetryWithEmptyResultRetiresThatTargetsOffer() async {
        let model = AppModel()
        model.settings.allowReviewedChanges = true
        let brewTarget = UpdateCheckTarget(source: .homebrew, identifier: brew.path, name: "Homebrew")
        let npmTarget = UpdateCheckTarget(source: .npm, identifier: "/a/bin/npm", name: "npm")
        let other = AvailableUpdate(name: "Other", package: "other", installed: "1.0.0", available: "2.0.0",
                                    source: .npm, executable: URL(fileURLWithPath: "/a/bin/npm"), isCask: false, storeURL: nil)
        var report = UpdateReport()
        report.merge(.init(check: .init(target: brewTarget, detail: "1 update", succeeded: true), updates: [update("stale")]))
        report.merge(.init(check: .init(target: npmTarget, detail: "1 update", succeeded: true), updates: [other]))
        // The production checker never emits offers in a failure batch, so seed the retained result
        // state directly: a successful offer whose coverage row has since been marked failed.
        report.sources = report.sources.map { check in
            check.target == brewTarget ? SourceCheck(target: brewTarget, detail: "Couldn’t finish.", succeeded: false) : check
        }
        model.updateReport = report
        let queued = update("queued")
        model.updateQueue.append(UpdateQueueItem(update: queued, upgrade: PackageUpgrade(queued)!))
        XCTAssertEqual(model.retryableUpdateTargets, [brewTarget])

        let retried = Box<Set<UpdateCheckTarget>?>(nil)
        AppEnvironment.current.checkUpdates = { _, _, _, _, _, retrying, emit in
            retried.value = retrying
            await emit(.result(UpdateCheckBatch(check: .init(target: brewTarget, detail: "No update.", succeeded: true))))
            await emit(.sourceFinished(.homebrew))
        }
        model.retryFailedUpdateChecks()

        await expectEventually { !model.checkingUpdates }
        XCTAssertEqual(retried.value, [brewTarget])
        XCTAssertEqual(model.updateReport?.updates.map(\.package), ["other"])
        XCTAssertEqual(model.updateQueue.map(\.update.package), ["queued"])
        XCTAssertEqual(model.updateReport?.failedTargets, [])
        XCTAssertEqual(model.updateSummary?.confirmedUpdates, 1)
    }

    func testUpdateCheckRefusesWhileUpdatesRun() async {
        let model = AppModel()
        model.settings.allowReviewedChanges = true
        let gate = Gate()
        AppEnvironment.current.upgrade = { upgrade, _ in
            await withCheckedContinuation { gate.continuation = $0 }
            return (.updated(upgrade.toVersion), "")
        }
        model.applyUpdates([update("alpha")])
        await expectEventually { model.updating && gate.continuation != nil }

        let checkCalls = Box(0)
        AppEnvironment.current.checkUpdates = { _, _, _, _, _, _, _ in checkCalls.value += 1 }
        model.checkUpdates()
        XCTAssertEqual(checkCalls.value, 0)
        XCTAssertTrue(model.notice?.hasPrefix("Wait for ") ?? false)

        gate.resume()
        await expectEventually { !model.updating }
    }

    func testCompletedUpdatesExcludeNonSemverNpmAndSyncSummaryMacScanActivityAndTools() async throws {
        let model = AppModel()
        model.settings.allowReviewedChanges = true
        let brewUpdate = update("alpha")
        let badNpm = AvailableUpdate(name: "TagPkg", package: "tagpkg", installed: "1.0.0", available: "latest",
                                     source: .npm, executable: URL(fileURLWithPath: "/a/bin/npm"), isCask: false, storeURL: nil)
        let brewTarget = UpdateCheckTarget(source: .homebrew, identifier: brew.path, name: "Homebrew")
        let report = UpdateReport(updates: [brewUpdate, badNpm],
                                  sources: [.init(target: brewTarget, detail: "ok", succeeded: true)])
        model.updateReport = report
        model.updateSummary = UpdateCheckSummary(report: report, ignored: [])
        model.macScan.updates = MacScanConsolidator.updateSlice(report)
        XCTAssertEqual(model.openUpdateCount, 1)
        XCTAssertEqual(model.updateSummary?.confirmedUpdates, 1)

        let toolChecks = Box(0)
        AppEnvironment.current.commandLineTools = {
            toolChecks.value += 1
            return CommandLineInventoryResult(packages: [], checks: [])
        }
        AppEnvironment.current.upgrade = { upgrade, _ in (.updated(upgrade.toVersion), "") }
        let startRevision = model.activityRevision

        model.applyUpdates([brewUpdate, badNpm])
        await expectEventually { !model.updating && !model.commandLineLoading && toolChecks.value == 1 }

        XCTAssertEqual(model.openUpdateCount, 0)
        XCTAssertEqual(model.updateSummary?.confirmedUpdates, 0)
        XCTAssertEqual(UpdateCheckSummary.load(from: AppPaths.updateSummary)?.confirmedUpdates, 0)
        XCTAssertEqual(model.macScan.updates?.confirmed, 0)
        XCTAssertGreaterThan(model.activityRevision, startRevision)
        XCTAssertNotNil(model.commandLine)
    }
}
