import Foundation
import ViperCore

extension AppModel {
    /// Moves one journaled Trash copy back off the main actor. Package installs, updates, quits, and permission resets are not restorable here.
    func putBackRecordedItem(originalPath: String, trashPath: String, name: String, eventID: String? = nil) {
        guard settings.allowReviewedChanges else {
            notice = "Viper is only looking right now (read-only). Turn on “Allow cleaning and updates” in Settings before restoring files from the Trash."
            return
        }
        guard activityRestoreTask == nil, operations.blocker(for: .restore) == nil else {
            notice = "Wait for the current change to finish before putting files back."
            return
        }
        guard !refuseUntilJournalReviewed() else { return }
        let matches = cachedActivityEvents.filter {
            (eventID == nil || eventID == $0.id) && $0.restore?.originalPath == originalPath && $0.restore?.trashPath == trashPath
        }
        guard matches.count == 1, let identity = matches.first?.restore?.identity else {
            notice = "This older entry cannot verify the Trash copy. Review it in Finder."
            return
        }
        guard startOperation(.restore) else { return }
        activityRestoreTask = Task {
            defer { activityRestoreTask = nil; endOperation(.restore) }
            let restored = await Task.detached(priority: .userInitiated) {
                UninstallExecutor.restore(fromTrash: trashPath, to: originalPath, expected: identity)
            }.value
            guard restored else {
                notice = "That copy couldn’t be put back. The Trash item may have changed or disappeared, or something is already at the original location."
                return
            }
            let item = RemovalJournalEntry.Item(path: originalPath, kind: "Files", outcome: "Put back", trashPath: trashPath, detail: "")
            do {
                try RemovalJournal.append(.init(name: name + " (put back)", items: [item]), to: AppPaths.removalJournal)
            } catch let error as JournalStore.Unreadable {
                settings.preservedJournals.insert(error.preservedAt.path)
                notice = error.localizedDescription
            } catch {
                notice = "The file was put back, but Viper couldn’t update its history. Review the original location before making another change."
            }
            activityRevision += 1
            refreshCapacity()
        }
    }

    /// Records an interrupted removal transaction into the permanent removal history and clears the Settings recovery notice.
    func dismissUnfinishedRemovalTransaction(_ id: UUID) {
        guard let transaction = unfinishedRemovalTransactions.first(where: { $0.id == id }) else { return }
        let items: [RemovalJournalEntry.Item] = if transaction.targets.isEmpty {
            [RemovalJournalEntry.Item(path: AppPaths.removalTransactions.path, kind: "Files", outcome: "Interrupted", trashPath: nil,
                                        detail: "Removal plan was interrupted before targets were recorded.")]
        } else {
            transaction.targets.map { target in
                RemovalJournalEntry.Item(
                    path: target.path,
                    kind: target.kind,
                    outcome: target.outcome ?? "Interrupted",
                    trashPath: target.trashPath,
                    detail: target.detail ?? (target.outcome == nil ? "Viper stopped before recording this item’s outcome." : ""),
                    trashIdentity: target.trashIdentity
                )
            }
        }
        do {
            try RemovalJournal.append(.init(date: transaction.updatedAt, name: transaction.name + " (interrupted)", items: items), to: AppPaths.removalJournal)
            settings.dismissedInterruptedRemovals.insert(id.uuidString)
            activityRevision += 1
        } catch let error as JournalStore.Unreadable {
            settings.preservedJournals.insert(error.preservedAt.path)
            notice = error.localizedDescription
        } catch {
            notice = "Viper couldn’t update its removal history, so the interrupted removal stays listed."
        }
    }

    func copyActivityExport(_ events: [ActivityEvent], redactPaths: Bool) {
        AppEnvironment.current.copySystemReport(ActivityTimeline.exportText(events, redactPaths: redactPaths))
        notice = redactPaths ? "Activity copied without file paths." : "Activity copied."
    }
}
