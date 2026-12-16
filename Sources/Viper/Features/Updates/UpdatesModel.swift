import AppKit
import SwiftUI
import ViperCore

enum UpdateState: Equatable {
    case queued, updating, cancelled
    case updated(String)
    case alreadyCurrent(String)
    case skipped(String)
    case failed(String)

    var isFinished: Bool { self != .queued && self != .updating }
    var label: String {
        switch self {
        case .queued: return "WAITING"
        case .updating: return "UPDATING"
        case .cancelled: return "CANCELLED"
        case .updated: return "UPDATED"
        case .alreadyCurrent: return "UP TO DATE"
        case .skipped: return "SKIPPED"
        case .failed: return "FAILED"
        }
    }
}

struct UpdateQueueItem: Identifiable {
    var id: String { update.id }
    let update: AvailableUpdate
    let upgrade: PackageUpgrade
    /// The write-ahead PackageOperation this item belongs to; nil for items queued before recovery journals existed.
    var operationID: UUID?
    var state: UpdateState = .queued
    var log = ""
    var progress: OperationProgress?
    var startedAt: Date?
}

extension AppModel {
    func updateState(for update: AvailableUpdate) -> UpdateState? { updateQueue.last { $0.id == update.id }?.state }

    /// Hides one reviewed version until a newer one appears. App Store notices can't be ignored.
    func ignoreUpdate(_ update: AvailableUpdate) {
        guard update.source != .appStore else { return }
        settings.ignoredUpdates.insert(update.ignoreKey)
        syncUpdateStateAfterChanges()
    }

    func stopIgnoring(_ update: AvailableUpdate) {
        settings.ignoredUpdates.remove(update.ignoreKey)
        syncUpdateStateAfterChanges()
    }
    func isIgnored(_ update: AvailableUpdate) -> Bool { settings.ignoredUpdates.contains(update.ignoreKey) }

    /// Confirmed updates still open — the count the Overview status tile and the Updates page share.
    var openUpdateCount: Int {
        (updateReport?.updates ?? []).filter { update in
            guard updateSourceEnabled(update.source), PackageUpgrade(update) != nil, !isIgnored(update) else { return false }
            switch updateState(for: update) {
            case .updated?, .alreadyCurrent?: return false
            default: return true
            }
        }.count
    }

    /// Queues reviewed Homebrew and npm updates. They run one at a time, each rechecked immediately before it starts.
    @discardableResult
    func applyUpdates(_ updates: [AvailableUpdate]) -> Bool {
        guard settings.allowReviewedChanges else {
            notice = "Viper is only looking right now (read-only). Turn on “Allow cleaning and updates” in Settings before updating software."
            return false
        }
        guard !refuseUntilJournalReviewed() else { return false }
        if let blocker = operations.blocker(for: .update) {
            notice = "Wait for \(blocker.activityName) to finish first."
            return false
        }
        let queued = updates.compactMap { update -> UpdateQueueItem? in
            guard updateSourceEnabled(update.source), !isIgnored(update), let upgrade = PackageUpgrade(update), !updateQueue.contains(where: { $0.id == update.id && !$0.state.isFinished }) else { return nil }
            return UpdateQueueItem(update: update, upgrade: upgrade)
        }
        guard !queued.isEmpty else { return false }
        guard let operationID = beginOperation(kind: .update, items: queued.compactMap({ .init(update: $0.update) })) else { return false }
        for var item in queued {
            updateQueue.removeAll { $0.id == item.id }
            item.operationID = operationID
            updateQueue.append(item)
        }
        runUpdateQueue()
        return true
    }

    private func runUpdateQueue() {
        guard !updating, updateQueue.contains(where: { $0.state == .queued }) else { return }
        startOperation(.update)
        Task {
            while let index = updateQueue.firstIndex(where: { $0.state == .queued }) {
                if let reason = ReviewedChangePolicy.waitingWorkBlocked(changesAllowed: settings.allowReviewedChanges, journalNeedsReview: !settings.preservedJournals.isEmpty) {
                    cancelPendingUpdates()
                    notice = reason
                    break
                }
                updateQueue[index].state = .updating
                updateQueue[index].startedAt = Date()
                let item = updateQueue[index]
                guard markOperation(item.operationID, item: item.id, state: .started) else {
                    updateQueue[index].state = .cancelled
                    _ = record(updateQueue[index])
                    cancelPendingUpdates()
                    break
                }
                let report: ProgressHandler = { progress in
                    Task { @MainActor in
                        guard let row = self.updateQueue.firstIndex(where: { $0.id == item.id && $0.state == .updating }) else { return }
                        self.updateQueue[row].progress = progress
                    }
                }
                let runningApps: Set<String> = item.upgrade.kind == .cask
                    ? Set(AppEnvironment.current.runningApplications().compactMap { $0.bundleURL?.lastPathComponent })
                    : []
                let result: (outcome: PackageProvider.UpgradeOutcome, log: String) = await Task.detached(priority: .utility) {
                    if item.upgrade.kind == .cask, !runningApps.isEmpty {
                        let prefix = item.upgrade.runtime.executable.deletingLastPathComponent().deletingLastPathComponent()
                        let appNames = UninstallPlanner.homebrewAppNames(for: item.upgrade.package, prefixes: [prefix])
                        if let active = PackageProvider.runningAppDisplayName(among: appNames, runningAppNames: runningApps) {
                            return (.skipped("\(active) is running. Quit it before updating so Homebrew doesn’t replace an open app."), "")
                        }
                    }
                    return await AppEnvironment.current.upgrade(item.upgrade, report)
                }.value
                guard let current = updateQueue.firstIndex(where: { $0.id == item.id }) else { continue }
                updateQueue[current].log = result.log
                switch result.outcome {
                case .updated(let version): updateQueue[current].state = .updated(version)
                case .alreadyCurrent(let version): updateQueue[current].state = .alreadyCurrent(version)
                case .skipped(let reason): updateQueue[current].state = .skipped(reason)
                case .failed(let reason): updateQueue[current].state = .failed(reason)
                }
                let ok = record(updateQueue[current])
                if case .updated = result.outcome { syncUpdateStateAfterChanges(completedItem: true) }
                else if case .alreadyCurrent = result.outcome { syncUpdateStateAfterChanges(completedItem: true) }
                guard ok else {
                    cancelPendingUpdates()
                    break
                }
            }
            commandLine = nil
            endOperation(.update)
            loadCommandLineTools()
        }
    }

    private func syncUpdateStateAfterChanges(completedItem: Bool = false) {
        if let report = updateReport {
            let summary = UpdateCheckSummary(checkedAt: report.checkedAt, confirmedUpdates: openUpdateCount,
                                             catalogNotices: report.catalogNotices.count, failedChecks: report.failedTargets.count)
            updateSummary = summary
            try? summary.save(to: AppPaths.updateSummary)
            if macScan.updates != nil {
                macScan.updates = MacScanConsolidator.UpdateSlice(confirmed: openUpdateCount,
                                                                    failedChecks: report.failedTargets.count,
                                                                    catalogNotices: report.catalogNotices.count,
                                                                    notCovered: report.notCovered.count,
                                                                    updaterNotices: report.updaterNotices.count)
            }
        } else if completedItem, let existing = updateSummary {
            let summary = UpdateCheckSummary(checkedAt: existing.checkedAt,
                                             confirmedUpdates: max(0, existing.confirmedUpdates - 1),
                                             catalogNotices: existing.catalogNotices,
                                             failedChecks: existing.failedChecks)
            updateSummary = summary
            try? summary.save(to: AppPaths.updateSummary)
        }
    }

    func cancelPendingUpdates() {
        for index in updateQueue.indices where updateQueue[index].state == .queued {
            updateQueue[index].state = .cancelled
            _ = record(updateQueue[index])
        }
    }

    /// Returns false when the journal could not be written. Callers must not start another change.
    @discardableResult
    private func record(_ item: UpdateQueueItem) -> Bool {
        let (outcome, version, detail): (String, String?, String) = {
            switch item.state {
            case .updated(let version): return ("Updated", version, "From \(item.upgrade.fromVersion).")
            case .alreadyCurrent(let version): return ("Already up to date", version, "")
            case .skipped(let reason): return ("Skipped", nil, reason)
            case .failed(let reason): return ("Update failed", nil, reason)
            case .cancelled: return ("Cancelled", nil, "Cancelled before it started. Nothing was changed.")
            default: return ("Unknown", nil, "")
            }
        }()
        let operationOK = !item.state.isFinished || markOperation(item.operationID, item: item.id, state: item.state == .cancelled ? .cancelled : .finished, outcome: outcome)
        let entry = InstallJournalEntry(appID: "update:" + item.upgrade.package, appName: item.update.name, source: item.update.source.rawValue, package: item.upgrade.package,
                                        runtime: item.upgrade.runtime.executable.path, outcome: outcome, version: version, detail: detail)
        do {
            installJournal = try InstallJournal.append(entry, to: AppPaths.installJournal)
            return operationOK
        } catch let error as JournalStore.Unreadable {
            installJournal.append(entry)
            settings.preservedJournals.insert(error.preservedAt.path)
            notice = error.localizedDescription
            return false
        } catch {
            installJournal.append(entry)
            notice = "Viper couldn’t update its install history, so it will not start another change until that succeeds."
            return false
        }
    }
}
