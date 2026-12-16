import AppKit
import SwiftUI
import ViperCore

enum CleanupTarget: String, Hashable { case junk = "Junk files", leftovers = "App leftovers", storage = "Large files" }

struct CleanupState {
    var report: CleanupReport?
    var selection: Set<String> = []
    var loading = false
    var working = false
    var progress = ""
    var message: String?
    var outcomes: [RemovalOutcome] = []

    var selectedItems: [RemovalItem] { (report?.items ?? []).filter { selection.contains($0.id) } }
    var selectedBytes: Int64 { selectedItems.reduce(0) { $0 + ($1.size ?? 0) } }
    var canPutBack: Bool { outcomes.contains { if case .removed(_?) = $0.result { return !$0.restored } else { return false } } }
}

extension AppModel {
    func cleanupState(_ target: CleanupTarget) -> CleanupState {
        switch target {
        case .junk: return junk
        case .leftovers: return leftovers
        case .storage: return storageCleanup
        }
    }

    private func updateCleanup(_ target: CleanupTarget, _ change: (inout CleanupState) -> Void) {
        switch target {
        case .junk: change(&junk)
        case .leftovers: change(&leftovers)
        case .storage: change(&storageCleanup)
        }
    }

    private var runningApplications: (identifiers: Set<String>, names: Set<String>, displayNames: [String: String]) {
        let running = AppEnvironment.current.runningApplications()
        var aliases = Set<String>()
        var displayNames: [String: String] = [:]
        for app in running {
            let display = app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? "Running app"
            let bundle = app.bundleURL.flatMap(Bundle.init(url:))
            let values = [app.localizedName, app.bundleURL?.deletingPathExtension().lastPathComponent,
                          bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String,
                          bundle?.object(forInfoDictionaryKey: "CFBundleExecutable") as? String,
                          app.bundleIdentifier?.split(separator: ".").last.map(String.init)].compactMap { $0?.lowercased() }
            aliases.formUnion(values)
            for value in values { displayNames[value] = display }
            if let identifier = app.bundleIdentifier { displayNames[identifier] = display }
        }
        return (Set(running.compactMap(\.bundleIdentifier) + [Bundle.main.bundleIdentifier].compactMap { $0 }), aliases, displayNames)
    }

    // MARK: Scanning

    func scanCleanup(_ target: CleanupTarget, macScanToken: UUID? = nil) {
        let check: MacScanCheck? = target == .junk ? .junk : (target == .leftovers ? .leftovers : nil)
        let scanKind: OperationKind? = target == .junk ? .junkScan : (target == .leftovers ? .leftoverScan : nil)
        guard target != .storage, let scanKind else {
            if let check {
                settleMacScan(check, token: macScanToken, .failed("\(check.title) cannot be scanned."))
            }
            return
        }
        if let blocker = operations.blocker(for: scanKind) {
            if let check {
                settleMacScan(check, token: macScanToken, .failed("Wait for \(blocker.activityName) to finish, then retry this check."))
            } else {
                notice = "Wait for \(blocker.activityName) to finish first."
            }
            return
        }
        guard !cleanupState(target).loading, !cleanupState(target).working, startOperation(scanKind) else {
            if let check {
                settleMacScan(check, token: macScanToken, .failed("\(check.title) is already being scanned."))
            }
            return
        }
        updateCleanup(target) { $0 = CleanupState(loading: true) }
        let running = runningApplications
        let environment = AppEnvironment.current
        let home = environment.homeDirectory
        cleanupTasks[target] = Task {
            defer {
                updateCleanup(target) { $0.loading = false }
                cleanupTasks[target] = nil
                endOperation(scanKind)
            }
            do {
                let scanning = Task.detached(priority: .utility) { () async throws -> CleanupReport in
                    switch target {
                    case .junk:
                        return try await environment.scanJunk(.init(home: home, temporaryDirectory: environment.temporaryDirectory,
                                                                     runningIdentifiers: running.identifiers, runningNames: running.names, displayNames: running.displayNames))
                    default:
                        let inventory = try environment.readApplications()
                        let installed = Set(inventory.applications.compactMap(\.bundleIdentifier)).union(running.identifiers)
                        return try await environment.scanLeftovers(home.appendingPathComponent("Library"), installed,
                                                                   Set(inventory.applications.flatMap(\.applicationGroups)),
                                                                   !inventory.unavailableFolders.isEmpty, inventory.unavailableFolders, environment.isKnownApplication)
                    }
                }
                let report = try await withTaskCancellationHandler { try await scanning.value } onCancel: { scanning.cancel() }
                updateCleanup(target) {
                    $0.report = report
                    $0.selection = settings.preselectRebuildableItems ? Set(report.items.filter(\.selectedByDefault).map(\.id)) : []
                }
                if let check {
                    let slice = MacScanConsolidator.cleanupSlice(report)
                    settleMacScan(check, token: macScanToken, .finished, junk: target == .junk ? slice : nil, leftovers: target == .leftovers ? slice : nil)
                }
            } catch is CancellationError {
                updateCleanup(target) { $0.message = "Scan cancelled. Nothing was changed." }
                if let check { settleMacScan(check, token: macScanToken, .cancelled("\(check.title) scan cancelled. Nothing was changed.")) }
            } catch {
                updateCleanup(target) { $0.message = "The scan couldn’t finish. Check that Viper can read your Library folder." }
                if let check { settleMacScan(check, token: macScanToken, .failed("The \(check.title.lowercased()) scan couldn’t finish. Check that Viper can read your Library folder.")) }
            }
        }
    }

    func cancelCleanupScan(_ target: CleanupTarget) { cleanupTasks[target]?.cancel() }

    func toggleCleanupItem(_ target: CleanupTarget, _ item: RemovalItem) {
        guard !cleanupState(target).working else { return }
        updateCleanup(target) { state in
            if state.selection.contains(item.id) { state.selection.remove(item.id) } else { state.selection.insert(item.id) }
        }
    }

    func setCleanupItems(_ target: CleanupTarget, _ items: [RemovalItem], selected: Bool) {
        guard !cleanupState(target).working else { return }
        updateCleanup(target) { state in
            for item in items { if selected { state.selection.insert(item.id) } else { state.selection.remove(item.id) } }
        }
    }

    // MARK: Cleaning

    /// One candidate list for both the confirmation and the operation, including selected
    /// old-only files that do not appear in the largest-file section.
    func selectedStorageCleanupFiles(for scan: ScanResult) -> [StorageFile] {
        let kept = Set(settings.keptFiles)
        return scan.cleanupCandidates.filter { storageSelection.contains($0.id) && !kept.contains($0.id) }
    }

    /// Moves the reviewed selection to the Trash. Ownership, running apps, location, and file identity are rechecked first.
    @discardableResult
    func cleanSelected(_ target: CleanupTarget) -> Bool {
        guard settings.allowReviewedChanges else {
            notice = "Viper is only looking right now (read-only). Turn on “Allow cleaning and updates” in Settings before moving files to the Trash."
            return false
        }
        guard !refuseUntilJournalReviewed() else { return false }
        if let blocker = operations.blocker(for: .cleanup) {
            notice = "Wait for \(blocker.activityName) to finish first."
            return false
        }
        let items: [RemovalItem]
        let environment = AppEnvironment.current
        if target == .storage {
            guard let scan, StorageScanner.canonicalPath(of: scan.root) == StorageScanner.canonicalPath(of: selectedFolder) else {
                notice = "This storage review belongs to another folder. Scan the current folder before cleaning."
                return false
            }
            let kept = Set(settings.keptFiles)
            storageSelection.subtract(kept)
            let beforeCount = storageSelection.count
            items = selectedStorageCleanupFiles(for: scan).compactMap { StorageCleanup.item(for: $0, home: environment.homeDirectory) }
            let validIDs = Set(items.map(\.id))
            storageSelection.formIntersection(validIDs)
            let changed = beforeCount - items.count
            storageCleanup = CleanupState(report: CleanupReport(items: items, kept: [], locations: [scan.root.path], unavailable: [], completedAt: Date()),
                                          selection: validIDs)
            if changed > 0 { notice = "\(changed) file\(changed == 1 ? "" : "s") changed since the scan or can’t be removed here, so \(changed == 1 ? "it was" : "they were") left alone." }
        } else {
            items = cleanupState(target).selectedItems
        }
        guard !items.isEmpty else { return false }
        let recorder: RemovalTransactionRecorder
        do {
            recorder = try RemovalTransactionRecorder(name: target.rawValue + " cleanup", items: items, url: AppPaths.removalTransactions)
        } catch let error as JournalStore.Unreadable {
            settings.preservedJournals.insert(error.preservedAt.path)
            notice = error.localizedDescription
            return false
        } catch {
            notice = "Viper couldn’t create its recovery journal, so no files were changed. Check that its Application Support folder is writable."
            return false
        }
        startOperation(.cleanup)
        updateCleanup(target) {
            $0.working = true
            $0.progress = "Checking each item again…"
            $0.outcomes = []
        }
        let running = runningApplications
        let home = environment.homeDirectory
        let temporary = environment.temporaryDirectory
        let mayContinue: @Sendable () async -> Bool = { [weak self] in await self?.reviewedChangesAreAllowed() ?? false }
        let progress: @Sendable (String) async -> Void = { [weak self] text in await self?.setCleanupProgress(target, text) }
        let record: UninstallExecutor.OutcomeRecorder = { outcome in
            do { try await recorder.record(outcome); return true }
            catch { return false }
        }
        Task {
            let outcomes = await Task.detached(priority: .userInitiated) { () -> [RemovalOutcome] in
                let inventory = target == .leftovers ? (try? environment.readApplications()) : nil
                let openFiles = target == .junk ? OpenFiles.captureSnapshot() : nil
                return await CleanupExecutor.trash(items, isAllowed: { item in
                    if target == .leftovers {
                        return LeftoverScanner.revalidationBlocker(item, library: home.appendingPathComponent("Library"),
                            inventory: inventory, runningIdentifiers: running.identifiers, isKnownApp: environment.isKnownApplication)
                    }
                    return Self.cleanupBlocker(item, target: target, home: home, temporary: temporary, running: running, openFiles: openFiles)
                }, mayContinue: mayContinue, trash: environment.trash, record: record, progress: progress)
            }.value
            updateCleanup(target) {
                $0.outcomes = outcomes
                $0.working = false
                let removed = Set(outcomes.filter { $0.result.succeeded }.map(\.id))
                $0.selection.subtract(removed)
            }
            do {
                guard outcomes.count == items.count else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try await recorder.complete(history: AppPaths.removalJournal)
            } catch let error as JournalStore.Unreadable {
                settings.preservedJournals.insert(error.preservedAt.path)
                notice = error.localizedDescription
            } catch {
                notice = "The operation stopped safely, but its recovery journal could not be finalized. Review the Trash and the removal history before trying again."
            }
            activityRevision += 1
            if target == .storage {
                let removed = Set(outcomes.filter { $0.result.succeeded }.map(\.id))
                storageSelection.subtract(removed)
            }
            refreshCapacity()
            endOperation(.cleanup)
        }
        return true
    }

    nonisolated private static func cleanupBlocker(_ item: RemovalItem, target: CleanupTarget, home: URL, temporary: URL,
                                                   running: (identifiers: Set<String>, names: Set<String>, displayNames: [String: String]),
                                                   openFiles: OpenFiles.Snapshot? = nil) -> String? {
        let outside = "This location isn’t one Viper cleans."
        switch target {
        case .junk:
            guard JunkScanner.allowedParents(home: home, temporaryDirectory: temporary).contains(item.parentPath) else { return outside }
            let library = home.appendingPathComponent("Library")
            let googleCaches = library.appendingPathComponent("Caches/Google").resolvingSymlinksInPath().standardizedFileURL.path
            if item.parentPath == googleCaches, !item.url.lastPathComponent.hasPrefix("AndroidStudio") { return outside }
            if let owner = JunkScanner.runningOwner(name: item.url.lastPathComponent, identifiers: running.identifiers, names: running.names, displayNames: running.displayNames) {
                return "\(owner) is open and uses this. Quit it and scan again."
            }
            if openFiles?.isInUse(item.url) ?? OpenFiles.isInUse(item.url) { return "An open app is using this. Quit it and scan again." }
            let xcodeRunning = running.identifiers.contains("com.apple.dt.Xcode")
            let simulatorRunning = running.identifiers.contains("com.apple.iphonesimulator")
            let derivedData = library.appendingPathComponent("Developer/Xcode/DerivedData").resolvingSymlinksInPath().standardizedFileURL.path
            if item.parentPath == derivedData, xcodeRunning { return "Xcode is open now. Quit it and scan again." }
            let simCaches = library.appendingPathComponent("Developer/CoreSimulator/Caches").resolvingSymlinksInPath().standardizedFileURL.path
            let deviceSupport = ["iOS DeviceSupport", "watchOS DeviceSupport", "macOS DeviceSupport"].map {
                library.appendingPathComponent("Developer/Xcode/\($0)").resolvingSymlinksInPath().standardizedFileURL.path
            }
            if (item.parentPath == simCaches || deviceSupport.contains(item.parentPath)), xcodeRunning || simulatorRunning {
                return "\(xcodeRunning ? "Xcode" : "Simulator") is open now. Quit it and scan again."
            }
        case .leftovers:
            return "App ownership must be checked before cleaning leftovers."
        case .storage:
            if let reason = StorageCleanup.blockedReason(item.url, home: home) { return reason }
        }
        return nil
    }

    private func setCleanupProgress(_ target: CleanupTarget, _ text: String) { updateCleanup(target) { $0.progress = text } }

    func putBackCleanup(_ target: CleanupTarget) {
        guard settings.allowReviewedChanges else {
            notice = "Viper is only looking right now (read-only). Turn on “Allow cleaning and updates” in Settings before restoring files from the Trash."
            return
        }
        guard !cleanupState(target).working else { return }
        guard operations.blocker(for: .restore) == nil else {
            notice = "Wait for the current change to finish before putting files back."
            return
        }
        guard !refuseUntilJournalReviewed() else { return }
        guard startOperation(.restore) else { return }
        let outcomes = cleanupState(target).outcomes
        updateCleanup(target) {
            $0.working = true
            $0.progress = "Putting files back…"
        }
        Task {
            defer { endOperation(.restore) }
            let restored = await Task.detached(priority: .userInitiated) {
                UninstallExecutor.restore(outcomes)
            }.value
            updateCleanup(target) {
                $0.outcomes = restored
                $0.working = false
            }
            let missed = restored.filter { if case .removed(_?) = $0.result { return !$0.restored } else { return false } }
            do { try RemovalJournal.append(.init(name: target.rawValue + " (put back)", outcomes: restored.filter(\.restored)), to: AppPaths.removalJournal) }
            catch let error as JournalStore.Unreadable {
                settings.preservedJournals.insert(error.preservedAt.path)
                notice = error.localizedDescription
            } catch { notice = "Files were put back, but Viper couldn’t update its removal history. Review the original locations before making another change." }
            activityRevision += 1
            if !missed.isEmpty { notice = "\(missed.count) item\(missed.count == 1 ? "" : "s") couldn’t be put back. The Trash copy may be gone, or something now exists at the original location." }
            refreshCapacity()
        }
    }

    func dismissCleanupResult(_ target: CleanupTarget) {
        updateCleanup(target) { $0.outcomes = [] }
        if target != .storage, cleanupState(target).report != nil { scanCleanup(target) }
    }

    /// Permanent deletion stays in Finder, where macOS owns confirmation and volume-specific behavior.
    func openTrash() {
        let trash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        guard NSWorkspace.shared.open(trash) else {
            notice = "The Trash couldn’t be opened. Open it from the Dock before permanently deleting anything."
            return
        }
    }
}
