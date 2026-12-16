import Foundation
import XCTest
@testable import Viper
@testable import ViperCore

@MainActor
final class AppModelUninstallTests: XCTestCase {
    private var root: URL!
    private var suite = ""
    private var app: InstalledApplication!

    override func setUp() async throws {
        suite = "viper-uninstall-model-" + UUID().uuidString
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite).resolvingSymlinksInPath()
        let home = root.appendingPathComponent("Home")
        let url = home.appendingPathComponent("Applications/Fixture.app")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "com.fixture.app", "CFBundleName": "Fixture", "CFBundleShortVersionString": "1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
        app = .init(name: "Fixture", bundleIdentifier: "com.fixture.app", version: "1", url: url, isSystem: false, isAppStore: false)
        let fixture = app!
        var env = AppEnvironment(supportDirectory: root.appendingPathComponent("support"), cachesDirectory: root.appendingPathComponent("caches"), defaults: UserDefaults(suiteName: suite)!)
        env.systemIntegration = false
        env.homeDirectory = home
        env.homebrewPrefixes = []
        env.runningApplications = { [] }
        env.readApplications = { .init(applications: FileManager.default.fileExists(atPath: fixture.url.path) ? [fixture] : [], searchedFolders: [home.appendingPathComponent("Applications").path], unavailableFolders: []) }
        env.commandLineTools = { .init(packages: [], checks: []) }
        env.trash = { _ in XCTFail("Unexpected related-file removal"); throw CocoaError(.fileWriteUnknown) }
        env.trashApplication = { _ in XCTFail("Unexpected app removal"); throw CocoaError(.fileWriteUnknown) }
        env.uninstallPackage = { _ in XCTFail("A real package manager must never run"); return .failed("Unexpected request") }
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

    private func model(changes: Bool = true, toolsKnown: Bool = true) -> AppModel {
        let model = AppModel()
        model.settings.allowReviewedChanges = changes
        if toolsKnown { model.commandLine = .init(packages: [], checks: []) }
        return model
    }

    private func review(_ model: AppModel, target: UninstallTarget? = nil) async throws -> UninstallPlan {
        model.beginUninstall(target ?? .app(app))
        let finished = await until { model.uninstallSession?.phase == .review && !model.operations.isActive(.uninstallReview) }
        XCTAssertTrue(finished)
        return try XCTUnwrap(model.uninstallSession?.plan)
    }

    private func makePreferences() throws -> URL {
        let url = AppEnvironment.current.homeDirectory.appendingPathComponent("Library/Preferences/com.fixture.app.plist")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("Fixture settings".utf8).write(to: url)
        return url
    }

    private func enableFixtureTrash() throws {
        let trash = root.appendingPathComponent("FixtureTrash")
        let journal = AppPaths.removalTransactions
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let move: UninstallExecutor.Trasher = { url in
            let transaction = try XCTUnwrap(RemovalTransactionJournal.load(from: journal).last)
            XCTAssertEqual(transaction.state, .inProgress)
            XCTAssertTrue(transaction.targets.contains { $0.path == url.path })
            let destination = trash.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
        AppEnvironment.current.trash = move
        AppEnvironment.current.trashApplication = { try move($0) }
    }

    func testReviewedAppAndSelectedDataAreJournaledAndCanBePutBack() async throws {
        let preferences = try makePreferences()
        try enableFixtureTrash()
        let model = model()
        let plan = try await review(model)
        XCTAssertEqual(model.uninstallSession?.selectedItems.map(\.id), [app.id])
        let related = try XCTUnwrap(plan.items.first { StorageScanner.canonicalPath(of: $0.url) == StorageScanner.canonicalPath(of: preferences) }, "Reviewed paths: \(plan.items.map(\.id)); expected: \(preferences.path); notes: \(plan.notes)")
        model.toggleUninstallItem(related)
        let initialRevision = model.activityRevision
        model.confirmUninstall()
        let finished = await until { !model.uninstalling && !model.inventoryLoading && !model.commandLineLoading }
        XCTAssertTrue(finished)
        XCTAssertGreaterThan(model.activityRevision, initialRevision)
        let revisionAfterUninstall = model.activityRevision
        let session = try XCTUnwrap(model.uninstallSession)
        XCTAssertEqual(session.phase, .finished)
        XCTAssertTrue(session.canPutBack)
        XCTAssertEqual(session.outcomes.count, 2)
        XCTAssertTrue(session.outcomes.allSatisfy { $0.result.succeeded })
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: preferences.path))
        XCTAssertEqual(RemovalTransactionJournal.load(from: AppPaths.removalTransactions).last?.state, .completed)
        XCTAssertEqual(RemovalJournal.load(from: AppPaths.removalJournal).last?.items.count, 2)
        XCTAssertNotNil(model.commandLine, "Tool inventory must refresh after the uninstall lock ends")
        model.putBackUninstalled()
        let refreshed = await until { model.uninstallSession?.restoring == false && !model.inventoryLoading && !model.commandLineLoading }
        XCTAssertTrue(refreshed)
        XCTAssertGreaterThan(model.activityRevision, revisionAfterUninstall)
        XCTAssertTrue(model.uninstallSession!.outcomes.allSatisfy(\.restored))
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: preferences.path))
        XCTAssertFalse(model.uninstallSession!.canPutBack)
        model.closeUninstall()
    }

    func testReadOnlyAndJournalBlockersAreVisibleAndPreventRemoval() async throws {
        let model = model(changes: false)
        _ = try await review(model)
        XCTAssertTrue(model.uninstallBlockReason?.contains("Read-only") == true)
        model.confirmUninstall()
        XCTAssertFalse(model.uninstalling)
        XCTAssertNotNil(model.uninstallSession?.failure)
        XCTAssertFalse(FileManager.default.fileExists(atPath: AppPaths.removalTransactions.path))
        model.settings.allowReviewedChanges = true
        model.settings.preservedJournals = ["fixture-unreadable-journal"]
        XCTAssertTrue(model.uninstallBlockReason?.contains("journal") == true)
        model.confirmUninstall()
        XCTAssertNotNil(model.uninstallSession?.failure)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.url.path))
        model.closeUninstall()
    }

    func testMissingToolInventoryLoadsToolsOnDemandSoRelatedDataIsFound() async throws {
        let preferences = try makePreferences()
        let toolScans = expectation(description: "Tool inventory requested once")
        AppEnvironment.current.commandLineTools = {
            toolScans.fulfill()
            return .init(packages: [], checks: [.init(name: "Homebrew", detail: "Checked.", succeeded: true)])
        }
        let model = model(toolsKnown: false)
        let plan = try await review(model)
        await fulfillment(of: [toolScans], timeout: 1)
        XCTAssertNotNil(model.commandLine)
        XCTAssertTrue(plan.canProceed)
        XCTAssertTrue(plan.items.contains { StorageScanner.canonicalPath(of: $0.url) == StorageScanner.canonicalPath(of: preferences) })
        XCTAssertTrue(plan.notes.isEmpty)
        model.closeUninstall()
    }

    func testFailedOnDemandToolInventoryStillKeepsRelatedDataClosed() async throws {
        let preferences = try makePreferences()
        for throwsError in [true, false] {
            AppEnvironment.current.commandLineTools = {
                if throwsError { throw CocoaError(.fileReadUnknown) }
                return .init(packages: [], checks: [.init(name: "npm", detail: "Failed.", succeeded: false)])
            }
            let model = model(toolsKnown: false)
            let plan = try await review(model)
            XCTAssertTrue(plan.canProceed)
            XCTAssertEqual(plan.items.map(\.id), [app.id])
            XCTAssertFalse(plan.notes.isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: preferences.path))
            model.closeUninstall()
        }
    }

    func testHomePathAliasDoesNotBlockAReviewedAppRemoval() async throws {
        let alias = root.appendingPathComponent("HomeAlias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: AppEnvironment.current.homeDirectory)
        AppEnvironment.current.homeDirectory = alias
        try enableFixtureTrash()
        let model = model()
        let plan = try await review(model)
        XCTAssertTrue(plan.canProceed)
        model.confirmUninstall()
        let finished = await until { !model.uninstalling && !model.inventoryLoading && !model.commandLineLoading }
        XCTAssertTrue(finished)
        XCTAssertTrue(model.uninstallSession!.outcomes[0].result.succeeded)
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.url.path))
        model.closeUninstall()
    }

    func testIncompleteOrFailedAppInventoryKeepsRelatedData() async throws {
        let preferences = try makePreferences()
        let fixture = app!
        for throwsError in [false, true] {
            AppEnvironment.current.readApplications = {
                if throwsError { throw CocoaError(.fileReadNoPermission) }
                return .init(applications: [fixture], searchedFolders: [], unavailableFolders: ["/Applications"])
            }
            let model = model()
            model.settings.preselectRebuildableItems = true
            let plan = try await review(model)
            XCTAssertTrue(plan.canProceed)
            XCTAssertEqual(plan.items.map(\.id), [app.id])
            XCTAssertFalse(plan.notes.isEmpty)
            XCTAssertTrue(FileManager.default.fileExists(atPath: preferences.path))
            model.closeUninstall()
        }
    }

    func testUnwritableJournalShowsFailureInReviewAndReleasesOperation() async throws {
        let model = model()
        _ = try await review(model)
        try FileManager.default.createDirectory(at: AppPaths.support, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: AppPaths.support.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: AppPaths.support.path) }
        model.confirmUninstall()
        XCTAssertFalse(model.uninstalling)
        XCTAssertEqual(model.uninstallSession?.phase, .review)
        XCTAssertTrue(model.uninstallSession?.failure?.contains("recovery journal") == true)
        XCTAssertNil(model.notice, "Sheet failures must not open a competing main-window alert")
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.url.path))
        model.closeUninstall()
    }

    func testCancelledTrashKeepsAppAndDataAndAllowsFreshReview() async throws {
        let preferences = try makePreferences()
        AppEnvironment.current.trashApplication = { _ in throw CocoaError(.userCancelled) }
        let model = model()
        let plan = try await review(model)
        model.setUninstallItems(plan.items, selected: true)
        model.confirmUninstall()
        let finished = await until { !model.uninstalling }
        XCTAssertTrue(finished)
        XCTAssertEqual(model.uninstallSession?.outcomes.count, 2)
        XCTAssertFalse(model.uninstallSession!.outcomes.contains { $0.result.succeeded })
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: preferences.path))
        let previousID = model.uninstallSession?.id
        try enableFixtureTrash()
        model.retryUninstallReview()
        let reviewed = await until { model.uninstallSession?.phase == .review && !model.operations.isActive(.uninstallReview) }
        XCTAssertTrue(reviewed)
        XCTAssertNotEqual(model.uninstallSession?.id, previousID)
        model.confirmUninstall()
        let removed = await until { !model.uninstalling && !model.inventoryLoading && !model.commandLineLoading }
        XCTAssertTrue(removed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: app.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: preferences.path), "Fresh review must reset optional selection")
        model.closeUninstall()
    }

    func testChangedAppIsSkippedAndRelatedDataIsKept() async throws {
        let preferences = try makePreferences()
        let model = model()
        let plan = try await review(model)
        model.setUninstallItems(plan.items, selected: true)
        try Data("changed".utf8).write(to: app.url.appendingPathComponent("Contents/new-file"))
        model.confirmUninstall()
        let finished = await until { !model.uninstalling }
        XCTAssertTrue(finished)
        XCTAssertFalse(model.uninstallSession!.outcomes.contains { $0.result.succeeded })
        XCTAssertTrue(FileManager.default.fileExists(atPath: preferences.path))
        model.closeUninstall()
    }

    func testPackageRemovalUsesInjectedManagerAndRefreshesToolsAfterCompletion() async throws {
        let tool = CommandLinePackage(name: "fixturetool", package: "fixturetool", version: "1", summary: nil, source: .homebrewFormula,
            runtime: .init(manager: .homebrew, executable: root.appendingPathComponent("bin/brew")), commands: ["fixturetool"], location: nil, isDependency: false, isBundledWithRuntime: false)
        let journal = AppPaths.removalTransactions
        AppEnvironment.current.uninstallPackage = { request in
            XCTAssertEqual(request.arguments, ["uninstall", "--formula", "fixturetool"])
            XCTAssertEqual(RemovalTransactionJournal.load(from: journal).last?.state, .inProgress)
            return .removed
        }
        let model = model()
        model.commandLine = .init(packages: [tool], checks: [])
        _ = try await review(model, target: .tool(tool))
        model.confirmUninstall()
        let finished = await until { !model.uninstalling && !model.inventoryLoading && !model.commandLineLoading }
        XCTAssertTrue(finished)
        XCTAssertEqual(model.uninstallSession?.outcomes.count, 1)
        XCTAssertTrue(model.uninstallSession!.outcomes[0].result.succeeded)
        XCTAssertFalse(model.uninstallSession!.canPutBack)
        XCTAssertEqual(model.commandLine?.packages.count, 0)
        model.closeUninstall()
    }

    func testLegacyIgnoredAppsDoNotResetOrHideCurrentSettings() throws {
        let data = Data(#"{"theme":"Website","allowReviewedChanges":true,"ignoredApplications":["id:com.fixture.app"]}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: data)
        XCTAssertEqual(settings.theme, .website)
        XCTAssertTrue(settings.allowReviewedChanges)
        XCTAssertFalse(settings.settingsWereReset)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]
        XCTAssertNil(encoded?["ignoredApplications"])
    }

    private actor TrashGate {
        var started = false
        private var continuation: CheckedContinuation<URL?, Error>?
        func move() async throws -> URL? {
            started = true
            return try await withCheckedThrowingContinuation { continuation = $0 }
        }
        func cancel() { continuation?.resume(throwing: CocoaError(.userCancelled)); continuation = nil }
    }

    func testQuitWaitsForAppTrashAndOtherMutationsRemainBlocked() async throws {
        let gate = TrashGate()
        AppEnvironment.current.trashApplication = { _ in try await gate.move() }
        let model = model()
        _ = try await review(model)
        model.confirmUninstall()
        let started = await until { await gate.started }
        XCTAssertTrue(started)
        XCTAssertTrue(model.uninstalling)
        XCTAssertNotNil(model.operations.blocker(for: .update))
        XCTAssertNotNil(model.operations.blocker(for: .cleanup))
        XCTAssertNotNil(model.operations.blocker(for: .resetSettings))
        model.closeUninstall()
        XCTAssertEqual(model.uninstallSession?.phase, .removing)
        var quitReplied = false
        XCTAssertTrue(model.prepareForQuit { quitReplied = true })
        XCTAssertFalse(quitReplied)
        await gate.cancel()
        let finished = await until { !model.uninstalling && quitReplied }
        XCTAssertTrue(finished)
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.url.path))
        model.closeUninstall()
    }

    private final class InventoryGate: @unchecked Sendable {
        private let lock = NSLock()
        private var reading = false
        private let release = DispatchSemaphore(value: 0)
        var started: Bool { lock.lock(); defer { lock.unlock() }; return reading }
        func read(_ app: InstalledApplication) -> AppInventoryResult {
            lock.lock(); reading = true; lock.unlock()
            release.wait()
            return .init(applications: [app], searchedFolders: [], unavailableFolders: [])
        }
        func finish() { release.signal() }
    }

    func testClosedReviewCannotPublishLateResultsAndQuitWaitsForCancellation() async throws {
        let gate = InventoryGate()
        let fixture = app!
        AppEnvironment.current.readApplications = { gate.read(fixture) }
        let model = model()
        model.beginUninstall(.app(app))
        let started = await until { gate.started }
        XCTAssertTrue(started)
        XCTAssertNotNil(model.operations.blocker(for: .resetSettings))
        model.closeUninstall()
        XCTAssertNil(model.uninstallSession)
        var quitReplied = false
        XCTAssertTrue(model.prepareForQuit { quitReplied = true })
        gate.finish()
        let finished = await until { !model.operations.isActive(.uninstallReview) && quitReplied }
        XCTAssertTrue(finished)
        XCTAssertNil(model.uninstallSession)
        XCTAssertNil(model.uninstallTask)
    }

    func testJournalWriteFailureAfterOnlyAppRemovalStaysInterrupted() async throws {
        let model = model()
        _ = try await review(model)
        let support = AppPaths.support
        let destination = root.appendingPathComponent("RemovedFixture.app")
        AppEnvironment.current.trashApplication = { url in
            try FileManager.default.moveItem(at: url, to: destination)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: support.path)
            return destination
        }
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: support.path) }
        model.confirmUninstall()
        let finished = await until { !model.uninstalling && !model.inventoryLoading && !model.commandLineLoading }
        XCTAssertTrue(finished)
        XCTAssertEqual(RemovalTransactionJournal.load(from: AppPaths.removalTransactions).last?.state, .inProgress)
        XCTAssertTrue(model.uninstallSession?.failure?.contains("recovery journal") == true)
        XCTAssertTrue(model.uninstallSession?.canPutBack == true)
        model.closeUninstall()
    }

    func testAutomaticSelectionIncludesCachesButNeverPreferencesOrAppData() async throws {
        let preferences = try makePreferences()
        let home = AppEnvironment.current.homeDirectory
        let cache = home.appendingPathComponent("Library/Caches/com.fixture.app")
        let data = home.appendingPathComponent("Library/Application Support/com.fixture.app")
        for url in [cache, data] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        let model = model()
        model.settings.preselectRebuildableItems = true
        _ = try await review(model)
        let selected = model.uninstallSession!.selectedItems
        XCTAssertTrue(selected.contains { $0.kind == .caches })
        XCTAssertFalse(selected.contains { $0.kind == .preferences || $0.kind == .appData })
        XCTAssertTrue(FileManager.default.fileExists(atPath: preferences.path))
        model.closeUninstall()
    }

    func testUnverifiedTrashResultNeverReportsSuccessOrRemovesRelatedData() async throws {
        let preferences = try makePreferences()
        let destination = root.appendingPathComponent("UnverifiedTrash.app")
        AppEnvironment.current.trashApplication = { _ in destination }
        let model = model()
        let plan = try await review(model)
        model.setUninstallItems(plan.items, selected: true)
        model.confirmUninstall()
        let finished = await until { !model.uninstalling }
        XCTAssertTrue(finished)
        XCTAssertFalse(model.uninstallSession!.outcomes.contains { $0.result.succeeded })
        XCTAssertTrue(FileManager.default.fileExists(atPath: app.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: preferences.path))
        model.closeUninstall()
    }
}
