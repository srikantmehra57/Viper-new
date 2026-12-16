import Foundation
import ViperCore

/// Recovery for install/update batches that never finished: plans are journaled before they run,
/// verified read-only at launch, and only retried after the user reviews them again.
extension AppModel {
    // MARK: Write-ahead journal

    /// Writes the plan before anything is queued or run. nil = journal couldn't be written; callers queue nothing.
    func beginOperation(kind: PackageOperation.Kind, items: [PackageOperation.Item]) -> UUID? {
        let operation = PackageOperation(kind: kind, items: items)
        do {
            try PackageOperationJournal.write(operation, to: AppPaths.packageOperations)
            packageOperations[operation.id] = operation
            return operation.id
        } catch let error as JournalStore.Unreadable {
            settings.preservedJournals.insert(error.preservedAt.path)
            notice = error.localizedDescription
            return nil
        } catch {
            notice = "Viper couldn’t create its recovery journal, so nothing was queued. Check that its Application Support folder is writable."
            return nil
        }
    }

    /// Updates one planned item and rewrites the journal. False means the write failed — don't start another change.
    @discardableResult
    func markOperation(_ id: UUID?, item itemID: String, state: PackageOperation.ItemState, outcome: String? = nil) -> Bool {
        guard let id,
              var operation = packageOperations[id] ?? PackageOperationJournal.load(from: AppPaths.packageOperations).first(where: { $0.id == id }),
              let index = operation.items.firstIndex(where: { $0.id == itemID }) else { return true }
        operation.items[index].state = state
        operation.items[index].outcome = outcome
        if state == .started { operation.items[index].startedAt = Date() }
        operation.updatedAt = Date()
        do {
            try PackageOperationJournal.write(operation, to: AppPaths.packageOperations)
            packageOperations[id] = operation
            return true
        } catch let error as JournalStore.Unreadable {
            packageOperations[id] = operation
            settings.preservedJournals.insert(error.preservedAt.path)
            notice = error.localizedDescription
            return false
        } catch {
            packageOperations[id] = operation
            notice = "Viper couldn’t update its recovery journal, so it will not start another change until that succeeds."
            return false
        }
    }

    // MARK: Launch reconciliation

    /// Loads unsettled, undismissed operations left by a previous run. An unreadable journal was already quarantined, so this is always a clean read.
    func loadInterruptedOperations() {
        let found = PackageOperationJournal.interrupted(PackageOperationJournal.load(from: AppPaths.packageOperations))
        for operation in found { packageOperations[operation.id] = operation }
        interruptedOperations = found
        guard !found.isEmpty else { return }
        notice = (notice.map { $0 + " " } ?? "") + "\(found.count) install/update run\(found.count == 1 ? "" : "s") didn’t finish. Viper is checking what completed; nothing will be retried without your review."
        verifyInterruptedOperations()
    }

    /// Sequentially asks each package manager what is installed now. Never changes anything; results land in recoveryStatuses.
    func verifyInterruptedOperations() {
        guard operations.blocker(for: .recoveryVerification) == nil else { return }
        let pending = interruptedOperations.flatMap { operation in operation.unfinished.map { (operation, $0) } }
        guard !pending.isEmpty else { return }
        startOperation(.recoveryVerification)
        let task = Task.detached(priority: .utility) {
            for (operation, item) in pending {
                if Task.isCancelled { return }
                let status = await AppEnvironment.current.verifyRecovery(operation.kind, item)
                await MainActor.run { self.recoveryStatuses["\(operation.id.uuidString):\(item.id)"] = status }
            }
        }
        recoveryVerifyTask = task
        Task {
            await task.value
            recoveryVerifyTask = nil
            endOperation(.recoveryVerification)
        }
    }

    // MARK: User actions

    /// Records each unfinished item as an interrupted outcome in the install history, then acknowledges the operation.
    /// If any journal write fails the operation stays listed.
    func dismissInterruptedOperation(_ id: UUID) {
        guard let operation = interruptedOperations.first(where: { $0.id == id }) else { return }
        for item in operation.unfinished {
            let version: String?
            let detail: String
            switch recoveryStatuses["\(id.uuidString):\(item.id)"] {
            case .completed(let now):
                version = now
                detail = "Viper stopped before recording the outcome. Verified afterwards: now on \(now)."
            case .notCompleted(let current):
                version = current
                detail = "Viper stopped before recording the outcome. Verified afterwards: not completed (currently \(current ?? "not installed"))."
            case .unknown(let reason):
                version = nil
                detail = "Viper stopped before recording the outcome. Verified afterwards: status unknown – \(reason)"
            case nil:
                version = nil
                detail = "Viper stopped before recording the outcome, and its current state wasn’t verified."
            }
            let entry = InstallJournalEntry(appID: operation.kind == .update ? "update:" + item.request.package : (item.catalogEntryID ?? item.request.package),
                                          appName: item.name, source: item.request.method.sourceLabel, package: item.request.package,
                                          runtime: item.request.runtime.executable.path, outcome: "Interrupted", version: version, detail: detail)
            do {
                installJournal = try InstallJournal.append(entry, to: AppPaths.installJournal)
            } catch let error as JournalStore.Unreadable {
                installJournal.append(entry)
                settings.preservedJournals.insert(error.preservedAt.path)
                notice = error.localizedDescription
                return
            } catch {
                installJournal.append(entry)
                notice = "Viper couldn’t update its install history, so the interrupted run stays listed."
                return
            }
        }
        var updated = operation
        updated.acknowledged = true
        updated.updatedAt = Date()
        do {
            try PackageOperationJournal.write(updated, to: AppPaths.packageOperations)
            packageOperations[id] = updated
            interruptedOperations.removeAll { $0.id == id }
            activityRevision += 1
        } catch let error as JournalStore.Unreadable {
            settings.preservedJournals.insert(error.preservedAt.path)
            notice = error.localizedDescription
        } catch {
            notice = "Viper couldn’t update its recovery journal, so the interrupted run stays listed."
        }
    }

    /// Sends unfinished install items through the full revalidating review — never a direct retry.
    func reviewInterruptedInstalls(_ id: UUID) {
        guard let operation = interruptedOperations.first(where: { $0.id == id }), operation.kind == .install else { return }
        let entryIDs = operation.unfinished.compactMap { item -> String? in
            guard let entryID = item.catalogEntryID, !recoveryCompleted(operationID: id, itemID: item.id) else { return nil }
            return entryID
        }
        page = .discover
        loadDiscover(detect: false)
        reviewInstall(entryIDs)
    }

    /// Updates are reviewed through a fresh check so dependency and version info is current.
    func recheckInterruptedUpdates() {
        page = .updates
        checkUpdates()
    }

    /// True when this update belongs to an interrupted run and wasn't verified as completed.
    func isInterruptedUpdate(_ update: AvailableUpdate) -> Bool {
        interruptedOperations.contains { operation in
            operation.kind == .update && operation.unfinished.contains { item in
                item.id == update.id && !recoveryCompleted(operationID: operation.id, itemID: item.id)
            }
        }
    }

    private func recoveryCompleted(operationID: UUID, itemID: String) -> Bool {
        if case .completed = recoveryStatuses["\(operationID.uuidString):\(itemID)"] { return true }
        return false
    }
}
