import Foundation
import ViperCore

struct DuplicateSearchState {
    var report: DuplicateReport?
    var selection: Set<String> = []
    var message: String?
    var outcomes: [RemovalOutcome] = []
    var working = false
    var progressText = ""

    var selectedFiles: [DuplicateFile] {
        guard let report else { return [] }
        return report.groups.flatMap(\.extras).filter { selection.contains($0.id) }
    }
    var selectedBytes: Int64 { selectedFiles.reduce(0) { $0 + $1.allocatedBytes } }
}

extension AppModel {
    /// A duplicate review is valid only for the folder that produced it. File fingerprints
    /// alone must never make a report from another root eligible for display or cleanup.
    var currentDuplicateReport: DuplicateReport? {
        guard let report = duplicateSearch.report,
              StorageScanner.canonicalPath(of: report.root) == StorageScanner.canonicalPath(of: selectedFolder) else { return nil }
        return report
    }

    func findDuplicates() {
        guard !findingDuplicates else { return }
        if let blocker = operations.blocker(for: .duplicateScan) {
            notice = "Wait for \(blocker.activityName) to finish first."
            return
        }
        guard settings.scanFolders.contains(selectedFolder.path) else {
            notice = "Choose a folder before searching for duplicates."
            return
        }
        guard !settings.excludedFolders.contains(where: { selectedFolder.path == $0 || selectedFolder.path.hasPrefix($0 + "/") }) else {
            notice = "This folder is excluded in Settings. Remove that exclusion or choose another folder."
            return
        }
        startOperation(.duplicateScan)
        duplicateSearch = DuplicateSearchState()
        let root = selectedFolder
        let exclusions = settings.excludedFolders.map { URL(fileURLWithPath: $0) }
        let hidden = settings.includeHiddenFiles
        let kept = Set(settings.keptFiles)
        let progress: @Sendable (DuplicateProgress) async -> Void = { [weak self] update in
            await self?.receiveDuplicateProgress(update)
        }
        let work = Task.detached(priority: .utility) {
            try await DuplicateFinder.find(root: root, excluding: exclusions, includeHiddenFiles: hidden, kept: kept, onProgress: progress)
        }
        duplicateWork = work
        Task {
            do {
                let report = try await work.value
                if StorageScanner.canonicalPath(of: report.root) == StorageScanner.canonicalPath(of: selectedFolder) {
                    duplicateSearch.report = report
                    duplicateSearch.message = "Duplicate search finished. No files were changed."
                } else {
                    duplicateSearch.message = "The folder changed before this search finished. Find duplicates in the new folder to review them."
                }
            } catch is CancellationError {
                duplicateSearch.message = "Duplicate search cancelled. No files were changed."
            } catch {
                duplicateSearch.message = "This folder could not be searched for duplicates. Check access or choose a different folder."
            }
            scanProgress.duplicates = nil
            duplicateWork = nil
            endOperation(.duplicateScan)
        }
    }

    func cancelDuplicateSearch() { duplicateWork?.cancel() }

    func toggleDuplicate(_ file: DuplicateFile) {
        guard !duplicateSearch.working, !file.retained, !file.kept else { return }
        if duplicateSearch.selection.contains(file.id) { duplicateSearch.selection.remove(file.id) }
        else { duplicateSearch.selection.insert(file.id) }
    }

    private func receiveDuplicateProgress(_ value: DuplicateProgress) { scanProgress.duplicates = value }
    private func setDuplicateProgressText(_ text: String) { duplicateSearch.progressText = text }

    /// Moves selected extra copies to the Trash. The retained original is never included. Bytes are hashed again first.
    func cleanDuplicateSelection() {
        guard settings.allowReviewedChanges else {
            notice = "Viper is only looking right now (read-only). Turn on “Allow cleaning and updates” in Settings before moving files to the Trash."
            return
        }
        guard !refuseUntilJournalReviewed() else { return }
        if let blocker = operations.blocker(for: .cleanup) {
            notice = "Wait for \(blocker.activityName) to finish first."
            return
        }
        guard let report = currentDuplicateReport else {
            duplicateSearch.selection = []
            notice = "This duplicate review belongs to another folder. Find duplicates in the current folder before cleaning."
            return
        }
        let environment = AppEnvironment.current
        let kept = Set(settings.keptFiles)
        duplicateSearch.selection.subtract(kept)
        let chosen = report.groups.flatMap(\.extras).filter { duplicateSearch.selection.contains($0.id) && !kept.contains($0.id) }
        let root = report.root.standardizedFileURL.pathComponents
        guard chosen.allSatisfy({ file in
            let path = file.url.standardizedFileURL.pathComponents
            return path.count > root.count && Array(path.prefix(root.count)) == root
        }) else {
            notice = "A reviewed copy is no longer inside this folder. Find duplicates again before cleaning."
            return
        }
        let items = chosen.compactMap { DuplicateCleanup.item(for: $0, home: environment.homeDirectory) }
        let validIDs = Set(items.map(\.id))
        duplicateSearch.selection.subtract(Set(chosen.map(\.id)).subtracting(validIDs))
        let skipped = chosen.count - items.count
        if skipped > 0 {
            notice = "\(skipped) cop\(skipped == 1 ? "y" : "ies") changed since the search or can’t be removed here, so \(skipped == 1 ? "it was" : "they were") left alone."
        }
        guard !items.isEmpty else { return }
        let originals = Dictionary(uniqueKeysWithValues: report.groups.compactMap { group in
            group.files.first(where: { $0.retained }).map { (group.digest, $0) }
        })
        let digests = Dictionary(uniqueKeysWithValues: chosen.map { ($0.id, $0.digest) })
        let expected = Dictionary(uniqueKeysWithValues: chosen.map { ($0.id, $0.logicalBytes) })
        let recorder: RemovalTransactionRecorder
        do {
            recorder = try RemovalTransactionRecorder(name: "Duplicate cleanup", items: items, url: AppPaths.removalTransactions)
        } catch let error as JournalStore.Unreadable {
            settings.preservedJournals.insert(error.preservedAt.path)
            notice = error.localizedDescription
            return
        } catch {
            notice = "Viper couldn’t create its recovery journal, so no files were changed. Check that its Application Support folder is writable."
            return
        }
        startOperation(.cleanup)
        duplicateSearch.working = true
        duplicateSearch.progressText = "Checking each copy again…"
        duplicateSearch.outcomes = []
        let home = environment.homeDirectory
        let mayContinue: @Sendable () async -> Bool = { [weak self] in await self?.reviewedChangesAreAllowed() ?? false }
        let progress: @Sendable (String) async -> Void = { [weak self] text in await self?.setDuplicateProgressText(text) }
        let record: UninstallExecutor.OutcomeRecorder = { outcome in
            do { try await recorder.record(outcome); return true }
            catch { return false }
        }
        Task {
            let outcomes = await Task.detached(priority: .userInitiated) {
                let openFiles = OpenFiles.captureSnapshot()
                return await CleanupExecutor.trash(items, isAllowed: { item in
                    if let reason = StorageCleanup.blockedReason(item.url, home: home) { return reason }
                    if openFiles.isInUse(item.url) { return "An open app is using this. Quit it and scan again." }
                    guard let digest = digests[item.id], let size = expected[item.id],
                          (try? DuplicateHasher.digest(of: item.url, expectedBytes: size)) == digest else {
                        return "The copy’s bytes no longer match the duplicate search, so it was left alone."
                    }
                    guard let original = originals[digest],
                          FileIdentity.read(original.url) == original.identity,
                          (try? DuplicateHasher.digest(of: original.url, expectedBytes: size)) == digest,
                          FileIdentity.read(original.url) == original.identity else {
                        return "The original changed or is unavailable. Search again before removing this copy."
                    }
                    return nil
                }, mayContinue: mayContinue, trash: environment.trash, record: record, progress: progress)
            }.value
            duplicateSearch.outcomes = outcomes
            duplicateSearch.working = false
            let removed = Set(outcomes.filter { $0.result.succeeded }.map(\.id))
            duplicateSearch.selection.subtract(removed)
            do {
                guard outcomes.count == items.count else { throw CocoaError(.fileWriteUnknown) }
                try await recorder.complete(history: AppPaths.removalJournal)
            } catch let error as JournalStore.Unreadable {
                settings.preservedJournals.insert(error.preservedAt.path)
                notice = error.localizedDescription
            } catch {
                notice = "The operation stopped safely, but its recovery journal could not be finalized. Review the Trash and the removal history before trying again."
            }
            activityRevision += 1
            refreshCapacity()
            endOperation(.cleanup)
        }
    }
}
