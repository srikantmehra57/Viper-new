import AppKit
import SwiftUI
import ViperCore

enum UninstallTarget {
    case app(InstalledApplication)
    case tool(CommandLinePackage)

    var name: String {
        switch self {
        case .app(let app): return app.name
        case .tool(let tool): return tool.name
        }
    }
}

struct UninstallSession: Identifiable {
    enum Phase { case scanning, review, removing, finished }
    let id = UUID()
    let target: UninstallTarget
    var plan: UninstallPlan?
    var selection: Set<String> = []
    var phase: Phase = .scanning
    var progress = "Finding related files…"
    var outcomes: [RemovalOutcome] = []
    var failure: String?
    var restoring = false

    var selectedItems: [RemovalItem] { (plan?.items ?? []).filter { $0.isRequired || selection.contains($0.id) } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + ($1.size ?? 0) } }
    var canPutBack: Bool { !restoring && outcomes.contains { if case .removed(let trash?) = $0.result { return !$0.restored && trash.path.isEmpty == false } else { return false } } }
}

extension AppModel {
    var packageOperationBusy: Bool { !operations.isIdle(OperationCoordinator.reads.union(OperationCoordinator.mutations)) }

    /// Discover and explain. Reads names and sizes only; nothing is changed until the user confirms.
    func beginUninstall(_ target: UninstallTarget) {
        guard uninstallSession == nil else { return }
        if let blocker = operations.blocker(for: .uninstallReview) {
            notice = "Wait for \(blocker.activityName) to finish first."
            return
        }
        startOperation(.uninstallReview)
        let session = UninstallSession(target: target)
        uninstallSession = session
        let env = AppEnvironment.current
        let cachedApplications = inventory?.applications ?? []
        let protected = Set([Bundle.main.bundleIdentifier].compactMap { $0 })
        uninstallTask = Task {
            defer {
                if uninstallSession?.id == session.id { uninstallTask = nil }
                endOperation(.uninstallReview)
            }
            do {
                if self.commandLine == nil {
                    self.loadCommandLineTools()
                    while self.commandLineLoading && self.commandLine == nil {
                        try Task.checkCancellation()
                        try await Task.sleep(nanoseconds: 25_000_000)
                    }
                }
                let resolvedTools = self.commandLine
                let toolOwnershipComplete = resolvedTools?.checks.allSatisfy(\.succeeded) ?? false
                let planning = Task.detached(priority: .userInitiated) {
                    let applications: [InstalledApplication]
                    let appOwnershipComplete: Bool
                    do {
                        let result = try env.readApplications()
                        applications = result.applications
                        appOwnershipComplete = result.unavailableFolders.isEmpty
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        applications = cachedApplications
                        appOwnershipComplete = false
                    }
                    try Task.checkCancellation()
                    let context = UninstallContext(home: env.homeDirectory, applications: applications,
                        tools: resolvedTools?.packages ?? [], protectedBundleIdentifiers: protected,
                        homebrewPrefixes: env.homebrewPrefixes,
                        ownershipIsComplete: appOwnershipComplete && toolOwnershipComplete)
                    switch target {
                    case .app(let app): return try UninstallPlanner.plan(for: app, context: context)
                    case .tool(let tool): return try UninstallPlanner.plan(for: tool, context: context)
                    }
                }
                let plan = try await withTaskCancellationHandler { try await planning.value } onCancel: { planning.cancel() }
                try Task.checkCancellation()
                // The sheet may have been closed and another opened meanwhile.
                guard uninstallSession?.id == session.id, uninstallSession?.phase == .scanning else { return }
                uninstallSession?.plan = plan
                uninstallSession?.selection = Set(plan.items.filter { $0.isRequired || (settings.preselectRebuildableItems && $0.selectedByDefault) }.map(\.id))
                uninstallSession?.phase = .review
            } catch is CancellationError {
            } catch {
                guard uninstallSession?.id == session.id else { return }
                uninstallSession?.failure = "Viper couldn’t finish looking for related files. Nothing was changed."
                uninstallSession?.phase = .review
            }
        }
    }

    func retryUninstallReview() {
        guard let session = uninstallSession, session.phase == .review || session.phase == .finished, !uninstalling else { return }
        closeUninstall()
        beginUninstall(session.target)
    }

    /// Visible on the review sheet as well as enforced at confirmation.
    var uninstallBlockReason: String? {
        guard let session = uninstallSession, session.phase == .review else { return nil }
        if !settings.allowReviewedChanges { return "Read-only mode is on. Enable reviewed changes to uninstall, then confirm the removal separately." }
        if !settings.preservedJournals.isEmpty { return "A recovery journal needs review. Open Settings and mark it reviewed before uninstalling." }
        if let blocker = operations.blocker(for: .uninstall) { return "Wait for \(blocker.activityName) to finish first." }
        if isRunning(session.target) { return "Quit \(session.target.name) before uninstalling." }
        return nil
    }

    private func uninstallFailure(_ message: String) {
        if uninstallSession != nil { uninstallSession?.failure = message }
        else { notice = message }
    }

    func toggleUninstallItem(_ item: RemovalItem) {
        guard !item.isRequired, uninstallSession?.phase == .review else { return }
        if uninstallSession?.selection.contains(item.id) == true { uninstallSession?.selection.remove(item.id) }
        else { uninstallSession?.selection.insert(item.id) }
    }

    func setUninstallItems(_ items: [RemovalItem], selected: Bool) {
        guard uninstallSession?.phase == .review else { return }
        for item in items where !item.isRequired {
            if selected { uninstallSession?.selection.insert(item.id) } else { uninstallSession?.selection.remove(item.id) }
        }
    }

    func isRunning(_ target: UninstallTarget) -> Bool {
        guard case .app(let app) = target else { return false }
        return !runningInstances(of: app).isEmpty
    }

    private func runningInstances(of app: InstalledApplication) -> [NSRunningApplication] {
        let path = app.url.standardizedFileURL.path
        return AppEnvironment.current.runningApplications().filter { $0.bundleURL?.standardizedFileURL.path == path }
    }

    /// Asks the app to quit normally, so it can save its work. Never force-quits.
    func quitUninstallTarget() {
        guard let session = uninstallSession, case .app(let app) = session.target else { return }
        runningInstances(of: app).forEach { $0.terminate() }
        Task {
            for _ in 0..<20 where isRunning(session.target) { try? await Task.sleep(nanoseconds: 250_000_000) }
            objectWillChange.send()
            if isRunning(session.target), uninstallSession?.id == session.id {
                uninstallFailure("\(app.name) is still open. It may be waiting for you to save something.")
            }
        }
    }

    /// Revalidate and execute. The executor rechecks every item immediately before it moves.
    func confirmUninstall() {
        guard settings.allowReviewedChanges else {
            uninstallFailure("Viper is only looking right now (read-only). Turn on “Allow cleaning and updates” in Settings before uninstalling anything.")
            return
        }
        guard settings.preservedJournals.isEmpty else {
            uninstallFailure("A journal couldn’t be read and was saved aside. Open Settings and mark it reviewed before Viper changes anything.")
            return
        }
        guard var session = uninstallSession, session.phase == .review, let plan = session.plan, plan.canProceed else { return }
        if let blocker = operations.blocker(for: .uninstall) {
            uninstallFailure("Wait for \(blocker.activityName) to finish first.")
            return
        }
        guard !isRunning(session.target) else {
            uninstallFailure("\(session.target.name) is still open. Quit it before uninstalling.")
            return
        }
        startOperation(.uninstall)
        session.failure = nil
        session.phase = .removing
        session.progress = "Starting…"
        uninstallSession = session
        let selection = session.selection
        let target = session.target
        let env = AppEnvironment.current
        let home = env.homeDirectory
        let attempted = plan.items.filter { $0.isRequired || selection.contains($0.id) }
        let recorder: RemovalTransactionRecorder
        do {
            recorder = try RemovalTransactionRecorder(name: plan.name, items: attempted, url: AppPaths.removalTransactions)
        } catch let error as JournalStore.Unreadable {
            settings.preservedJournals.insert(error.preservedAt.path)
            session.phase = .review
            session.failure = error.localizedDescription
            uninstallSession = session
            endOperation(.uninstall)
            return
        } catch {
            session.phase = .review
            session.failure = "Viper couldn’t create its recovery journal, so nothing was removed. Check that its Application Support folder is writable."
            uninstallSession = session
            endOperation(.uninstall)
            return
        }
        let running: @Sendable () async -> Bool = { [weak self] in await self?.isRunning(target) ?? true }
        let mayContinue: @Sendable () async -> Bool = { [weak self] in await self?.reviewedChangesAreAllowed() ?? false }
        let progress: @Sendable (String) async -> Void = { [weak self] text in await self?.setUninstallProgress(text) }
        let record: UninstallExecutor.OutcomeRecorder = { outcome in
            do { try await recorder.record(outcome); return true }
            catch { return false }
        }
        Task {
            let outcomes = await Task.detached(priority: .userInitiated) {
                await UninstallExecutor.execute(plan, selected: selection, home: home, isRunning: running, mayContinue: mayContinue,
                    trash: env.trash, trashApplication: env.trashApplication, uninstallPackage: env.uninstallPackage, record: record, progress: progress)
            }.value
            do {
                guard !outcomes.contains(where: {
                    if case .skipped(let reason) = $0.result { return reason.contains("recovery journal could not be updated") }
                    return false
                }) else { throw CocoaError(.fileWriteUnknown) }
                try await recorder.complete(history: AppPaths.removalJournal)
            } catch let error as JournalStore.Unreadable {
                settings.preservedJournals.insert(error.preservedAt.path)
                uninstallFailure(error.localizedDescription)
            } catch {
                uninstallFailure("The removal stopped safely, but its recovery journal could not be finalized. Review the Trash and removal history before trying again.")
            }
            uninstallSession?.outcomes = outcomes
            uninstallSession?.phase = .finished
            endOperation(.uninstall)
            activityRevision += 1
            // Refresh only after releasing the mutation lock, so tool inventory can run.
            if outcomes.contains(where: { $0.result.succeeded }) { refreshAfterRemoval() }
        }
    }

    private func setUninstallProgress(_ text: String) { uninstallSession?.progress = text }

    func putBackUninstalled() {
        guard settings.allowReviewedChanges else {
            uninstallFailure("Viper is only looking right now (read-only). Turn on “Allow cleaning and updates” in Settings before restoring files from the Trash.")
            return
        }
        guard operations.blocker(for: .restore) == nil else {
            uninstallFailure("Wait for the current change to finish before putting files back.")
            return
        }
        guard settings.preservedJournals.isEmpty else {
            uninstallFailure("A recovery journal needs review in Settings before putting files back.")
            return
        }
        guard let session = uninstallSession, session.phase == .finished, !session.restoring else { return }
        uninstallSession?.failure = nil
        guard startOperation(.restore) else { return }
        uninstallSession?.restoring = true
        let sessionID = session.id
        let targetName = session.target.name
        let outcomes = session.outcomes
        Task {
            let restored = await Task.detached(priority: .userInitiated) {
                UninstallExecutor.restore(outcomes)
            }.value
            if uninstallSession?.id == sessionID {
                uninstallSession?.outcomes = restored
                uninstallSession?.restoring = false
            }
            let reportFailure: (String) -> Void = { message in
                if self.uninstallSession?.id == sessionID { self.uninstallFailure(message) }
                else { self.notice = message }
            }
            let missed = restored.filter { if case .removed(let trash?) = $0.result { return !$0.restored && !trash.path.isEmpty } else { return false } }
            do { try RemovalJournal.append(.init(name: targetName + " (put back)", outcomes: restored.filter(\.restored)), to: AppPaths.removalJournal) }
            catch let error as JournalStore.Unreadable {
                settings.preservedJournals.insert(error.preservedAt.path)
                reportFailure(error.localizedDescription)
            } catch { reportFailure("Files were put back, but Viper couldn’t update its removal history. Review the original locations before making another change.") }
            if !missed.isEmpty { reportFailure("\(missed.count) item\(missed.count == 1 ? "" : "s") couldn’t be put back, because the Trash copy is gone or something now exists at the original location. Check the Trash in Finder.") }
            activityRevision += 1
            endOperation(.restore)
            refreshAfterRemoval()
        }
    }

    func closeUninstall() {
        guard uninstallSession?.phase != .removing, uninstallSession?.restoring != true else { return }
        uninstallTask?.cancel()
        uninstallTask = nil
        uninstallSession = nil
    }

    /// Surfaces removals that never finished recording, so a crash or forced quit can't be silently forgotten.
    /// Each interrupted transaction is reported once; Settings keeps the full list.
    /// True when a journal was unreadable. Callers stop before changing files.
    func refuseUntilJournalReviewed() -> Bool {
        guard !settings.preservedJournals.isEmpty else { return false }
        notice = "A journal couldn’t be read and was saved aside. Open Settings and mark it reviewed before Viper changes anything."
        return true
    }

    func preserveUnreadableJournals() {
        let found = [
            JournalStore.quarantineIfUnreadable(AppPaths.removalTransactions, as: [RemovalTransaction].self),
            JournalStore.quarantineIfUnreadable(AppPaths.removalJournal, as: [RemovalJournalEntry].self),
            JournalStore.quarantineIfUnreadable(AppPaths.installJournal, as: [InstallJournalEntry].self),
            JournalStore.quarantineIfUnreadable(AppPaths.packageOperations, as: [PackageOperation].self)
        ].compactMap { $0?.path }
        guard !found.isEmpty else { return }
        settings.preservedJournals.formUnion(found)
        notice = "A journal couldn’t be read and was saved aside. Open Settings and mark it reviewed before Viper changes anything."
    }

    func markPreservedJournalsReviewed() { settings.preservedJournals = [] }

    func reconcileUnfinishedTransactions() {
        let committed = Set(RemovalJournal.load(from: AppPaths.removalJournal).map(\.id))
        let unfinished = RemovalTransactionJournal.load(from: AppPaths.removalTransactions)
            .filter { $0.state == .inProgress && !committed.contains($0.id) && !settings.acknowledgedInterruptedRemovals.contains($0.id.uuidString) }
        guard !unfinished.isEmpty else { return }
        settings.acknowledgedInterruptedRemovals.formUnion(unfinished.map { $0.id.uuidString })
        let names = unfinished.map(\.name).joined(separator: ", ")
        notice = "\(unfinished.count) removal\(unfinished.count == 1 ? "" : "s") didn’t finish recording (\(names)). Viper or the Mac may have stopped mid-operation. Check the Trash, then open Settings to review the recovery journal."
    }

    func refreshAfterRemoval() {
        commandLine = nil
        loadApplications()
        if catalog != nil { installEnvironment = nil }
    }
}
