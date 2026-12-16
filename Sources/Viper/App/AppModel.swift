import AppKit
import SwiftUI
import ViperCore

enum Page: String, CaseIterable, Identifiable {
    case overview = "Overview", system = "System", storage = "Storage", uninstaller = "Uninstaller"
    case leftovers = "Junk & Leftovers", memory = "Memory", updates = "Updates", privacy = "Privacy", discover = "Discover & Install", settings = "Settings"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .system: return "laptopcomputer"
        case .storage: return "internaldrive"
        case .uninstaller: return "app.badge"
        case .leftovers: return "tray"
        case .memory: return "memorychip"
        case .updates: return "arrow.down.circle"
        case .privacy: return "hand.raised"
        case .discover: return "plus.app"
        case .settings: return "gearshape"
        }
    }
}

/// Where one update source stands while a check streams in per-target results.
enum UpdateSourcePhase: Equatable {
    case waiting
    case checking(String)
    case finished
}

/// High-frequency progress updates live here instead of on `AppModel`, so 150ms scan ticks don't invalidate
/// `Sidebar`, `ViperMenu`, or unrelated views.
@MainActor
final class ScanProgressModel: ObservableObject {
    @Published var storage: ScanProgress?
    @Published var duplicates: DuplicateProgress?
    @Published var catalog: String = ""
}

@MainActor
final class AppModel: ObservableObject {
    /// Prevents settings side effects from re-entering while they update journals or notices.
    private var applyingSettingEffects = false
    /// Avoids reloading activity cache during init before all journals are loaded.
    private var isInitializing = true
    /// Prevents recursive re-entry when notice `didSet` joins concurrent alerts.
    private var updatingNotice = false
    @Published var settings = AppSettings.load() {
        didSet {
            settings.save()
            if settings.theme != oldValue.theme { applyAppearance() }
            guard !applyingSettingEffects else { return }
            let turnedOff = oldValue.allowReviewedChanges && !settings.allowReviewedChanges
            let journalBlocked = settings.preservedJournals.count > oldValue.preservedJournals.count
            guard turnedOff || journalBlocked else { return }
            applyingSettingEffects = true
            defer { applyingSettingEffects = false }
            let hadWaiting = installQueue.contains { $0.state == .queued } || updateQueue.contains { $0.state == .queued }
            cancelPendingInstalls()
            cancelPendingUpdates()
            if hadWaiting && settings.preservedJournals.count == oldValue.preservedJournals.count {
                notice = "Waiting installs and updates were cancelled. Anything already running will finish."
            }
        }
    }
    @Published var page: Page = .overview
    /// Pages whose technical details are showing under the hero. Closed by default.
    @Published var expandedDetails: Set<Page> = []
    /// The one-time "let Viper make changes" question, and what to run once it's answered yes.
    @Published var showingChangeConsent = false
    var pendingConsentAction: (() -> Void)?
    /// Smart Care's one-click run. Logic lives in SmartCareModel.swift.
    @Published var smartCare = SmartCareRun()
    /// Whether the quick-tools palette is up; presentation and actions live in QuickToolsModel.swift.
    @Published var showingQuickTools = false
    @Published var systemState = SystemPageState()
    var systemReadTask: Task<Void, Never>?
    // Cleanup, updates, and privacy actions. Logic lives in CleanupModel.swift, UpdatesModel.swift, and PrivacyModel.swift.
    @Published var leftovers = CleanupState()
    @Published var junk = CleanupState()
    /// Set when Scan my Mac opens Junk or Leftovers, so that page shows the check the user asked to review.
    @Published var requestedCleanupTab: CleanupTarget?
    @Published var macScan = MacScanSession()
    var macScanTokens: [MacScanCheck: UUID] = [:]
    @Published var storageSelection: Set<String> = []
    @Published var storageCleanup = CleanupState()
    @Published var updateQueue: [UpdateQueueItem] = []
    var cleanupTasks: [CleanupTarget: Task<Void, Never>] = [:]
    /// One table for what Viper is doing; every busy flag below is computed from it.
    @Published private(set) var operations = OperationCoordinator()
    private(set) var quitting = false
    private var idleWaiters: [(kinds: Set<OperationKind>, perform: () -> Void)] = []
    var cleaning: Bool { operations.isActive(.cleanup) }
    var updating: Bool { operations.isActive(.update) }
    // nil uses all eligible updates. An explicit empty selection means none.
    @Published var updateSelection: Set<String>?
    @Published var updateReport: UpdateReport?
    var checkingUpdates: Bool { operations.isActive(.updateCheck) }
    /// Per-source progress while a check runs; only sources in the current check appear here.
    @Published var updateSourcePhases: [UpdateSource: UpdateSourcePhase] = [:]
    @Published var updateMessage: String?
    private var updateCheckTask: Task<[String], Error>?
    /// Install/update batches a previous run left unsettled; each is verified read-only and needs review before anything retries.
    @Published var interruptedOperations: [PackageOperation] = []
    /// Verification results for unfinished items, keyed "operationID:itemID".
    @Published var recoveryStatuses: [String: RecoveryStatus] = [:]
    var verifyingRecovery: Bool { operations.isActive(.recoveryVerification) }
    /// The operation journal mirrored in memory; each item change is one read-modify-write.
    var packageOperations: [UUID: PackageOperation] = [:]
    var recoveryVerifyTask: Task<Void, Never>?
    @Published var capacity: VolumeCapacity?
    @Published var capacityError: String?
    /// Result of a best-effort probe of a TCC-protected folder; nil while checking.
    @Published var fullDiskAccess: Bool?
    @Published var selectedFolder: URL = FileManager.default.homeDirectoryForCurrentUser
    @Published var scan: ScanResult?
    @Published var scanSummary: StoredScanSummary?
    /// The scan before the latest one, kept so Overview can show which folders grew.
    @Published var previousScanSummary: StoredScanSummary?
    /// The last completed update check, kept so Overview can show it across launches.
    @Published var updateSummary: UpdateCheckSummary?
    var scanning: Bool { operations.isActive(.storageScan) }
    /// High-frequency storage/catalog progress; `progress` and `catalogProgress` proxy here.
    let scanProgress = ScanProgressModel()
    var progress: ScanProgress? {
        get { scanProgress.storage }
        set { scanProgress.storage = newValue }
    }
    @Published var scanMessage: String?
    @Published var duplicateSearch = DuplicateSearchState()
    var duplicateWork: Task<DuplicateReport, Error>?
    var findingDuplicates: Bool { operations.isActive(.duplicateScan) }
    @Published var inventory: AppInventoryResult?
    var inventoryLoading: Bool { operations.isActive(.appInventory) }
    @Published var inventoryMessage: String?
    @Published var commandLine: CommandLineInventoryResult?
    var commandLineLoading: Bool { operations.isActive(.commandLineInventory) }
    @Published var commandLineMessage: String?
    @Published var notice: String? {
        didSet {
            guard !updatingNotice else { return }
            guard let incoming = notice?.trimmingCharacters(in: .whitespacesAndNewlines), !incoming.isEmpty else {
                if let raw = notice, raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    updatingNotice = true
                    notice = nil
                    updatingNotice = false
                }
                return
            }
            guard let previous = oldValue?.trimmingCharacters(in: .whitespacesAndNewlines), !previous.isEmpty else { return }
            guard !incoming.hasPrefix(previous) else { return }
            let existingParts = previous.components(separatedBy: "\n\n")
            updatingNotice = true
            notice = existingParts.contains(incoming) ? previous : previous + "\n\n" + incoming
            updatingNotice = false
        }
    }
    private var scanTask: Task<ScanResult, Error>?
    private var inventoryTask: Task<AppInventoryResult, Error>?
    private var commandLineTask: Task<CommandLineInventoryResult, Error>?
    // Uninstaller. Logic lives in UninstallModel.swift.
    @Published var uninstallSession: UninstallSession?
    var uninstalling: Bool { operations.isActive(.uninstall) }
    var uninstallTask: Task<Void, Never>?
    // Memory. Logic lives in MemoryModel.swift.
    @Published var memory = MemoryState()
    var freeingMemory: Bool { operations.isActive(.freeMemory) || operations.isActive(.forceQuit) }
    var memoryScanTask: Task<Void, Never>?
    @Published var startupItems = StartupPageState()
    var startupTask: Task<Void, Never>?
    /// The five-second refresh loop behind the Memory page; non-nil while it runs.
    @Published var memoryRefreshTask: Task<Void, Never>?
    /// The previous scan's second sample, so a refresh tick can measure CPU% across the gap.
    var lastMemorySample: (taken: Date, processes: [ProcessSample])?
    /// Apple-signature verdicts shared across scans; helpers in one bundle cost one check.
    let signatureCache = SignatureCache()
    /// The facts the last memory scan was built on, kept so stops can recheck protection.
    var memoryInput: MemoryAdvisor.Input?
    /// Local launch/activation history used by the memory advisor. Never leaves this Mac.
    var usageHistory = UsageHistory.load(from: AppPaths.appUsage)
    @Published var appSizes: [String: AppInventoryOrder.Size] = [:]
    @Published var appSpotlightUse: [String: Date] = [:]
    var appSizeTask: Task<Void, Never>?
    private var usageHistorySaveTask: Task<Void, Never>?
    var permissionResetTask: Task<Void, Never>?
    var resettingPermissions: Bool { operations.isActive(.permissionReset) }
    var maintenanceBusy: Bool { operations.isActive(.restore) || uninstalling || cleaning || updating || freeingMemory || resettingPermissions }
    /// Starts `kind`; false when blocked — callers guard on `operations.blocker(for:)` first.
    @discardableResult
    func startOperation(_ kind: OperationKind) -> Bool { operations.begin(kind) }
    /// Ends `kind` and runs any quit/settle waiters whose kinds are now all idle.
    func endOperation(_ kind: OperationKind) {
        operations.end(kind)
        let ready = idleWaiters.filter { operations.isIdle($0.kinds) }
        idleWaiters.removeAll { operations.isIdle($0.kinds) }
        for waiter in ready { whenIdle(waiter.kinds, perform: waiter.perform) }
    }
    /// Runs `perform` immediately when nothing in `kinds` is active, otherwise once they all settle.
    func whenIdle(_ kinds: Set<OperationKind>, perform: @escaping () -> Void) {
        if operations.isIdle(kinds) { perform(); return }
        idleWaiters.append((kinds, perform))
    }
    /// Waiting installs/updates are cancelled and checks unwind; anything already running finishes and records its outcome first.
    /// Returns true when Viper must wait, calling `reply` once it's safe to quit.
    func prepareForQuit(then reply: @escaping () -> Void) -> Bool {
        quitting = true
        cancelPendingInstalls()
        cancelPendingUpdates()
        scanTask?.cancel()
        cleanupTasks.values.forEach { $0.cancel() }
        memoryScanTask?.cancel()
        memoryRefreshTask?.cancel()
        memoryRefreshTask = nil
        startupTask?.cancel()
        appSizeTask?.cancel()
        inventoryTask?.cancel()
        commandLineTask?.cancel()
        updateCheckTask?.cancel()
        detectionTask?.cancel()
        catalogRefreshTask?.cancel()
        reviewTask?.cancel()
        recoveryVerifyTask?.cancel()
        systemReadTask?.cancel()
        duplicateWork?.cancel()
        if uninstallSession?.phase == .scanning { uninstallTask?.cancel() }
        saveUsageHistoryNow()
        let settle = OperationCoordinator.mutations
            .union(OperationCoordinator.reads)
            .union([.recoveryVerification, .systemCheck, .storageScan, .duplicateScan, .junkScan, .leftoverScan])
        guard !operations.isIdle(settle) else { return false }
        whenIdle(settle, perform: reply)
        return true
    }
    /// Shown in the sidebar only while Viper is changing something.
    var activityLabel: String? {
        if operations.isActive(.restore) { return "RESTORING" }
        if uninstalling { return "UNINSTALLING" }
        if cleaning { return "CLEANING" }
        if updating { return "UPDATING" }
        if installing { return "INSTALLING" }
        if freeingMemory { return "FREEING MEMORY" }
        if resettingPermissions { return "RESETTING PERMISSIONS" }
        if macScan.isRunning { return "SCANNING" }
        return nil
    }

    /// Shown in `ViperMenu` so every active check or operation is represented accurately.
    var menuStatusLabel: String {
        if operations.isActive(.restore) { return "Viper · Restoring" }
        if uninstalling { return "Viper · Uninstalling" }
        if cleaning { return "Viper · Cleaning" }
        if updating { return "Viper · Updating" }
        if installing { return "Viper · Installing apps" }
        if freeingMemory { return "Viper · Freeing memory" }
        if resettingPermissions { return "Viper · Resetting permissions" }
        if macScan.isRunning { return "Viper · Scanning your Mac" }
        if scanning { return "Viper · Scanning storage" }
        if findingDuplicates { return "Viper · Finding duplicates" }
        if checkingUpdates { return "Viper · Checking updates" }
        if readingSystem { return "Viper · Reading system" }
        if memory.loading { return "Viper · Scanning memory" }
        if startupItems.loading { return "Viper · Reading login items" }
        if leftovers.loading || junk.loading { return "Viper · Scanning for junk" }
        if detectingInstalls || refreshingCatalog || reviewTask != nil { return "Viper · Checking apps" }
        if inventoryLoading || commandLineLoading || appSizeTask != nil { return "Viper · Reading installed apps" }
        if operations.isActive(.uninstallReview) { return "Viper · Preparing uninstall" }
        if verifyingRecovery { return "Viper · Verifying recovery" }
        return "Viper · Running, idle"
    }
    // Discover & Install. Logic lives in InstallModel.swift.
    @Published var catalog: Catalog?
    @Published var catalogMessage: String?
    @Published var installEnvironment: InstallEnvironment?
    var detectingInstalls: Bool { operations.isActive(.installDetection) }
    @Published var catalogMetadata = CatalogMetadataCache()
    var refreshingCatalog: Bool { operations.isActive(.catalogRefresh) }
    var catalogProgress: String {
        get { scanProgress.catalog }
        set { scanProgress.catalog = newValue }
    }
    @Published var installSelection: [String] = []
    @Published var npmRuntimeID: String?
    @Published var installReview: InstallReview?
    @Published var prerequisite: PackageManager?
    @Published var installQueue: [InstallQueueItem] = []
    var installing: Bool { operations.isActive(.install) }
    @Published var installJournal: [InstallJournalEntry] = [] {
        didSet { if !isInitializing { activityRevision += 1 } }
    }
    /// Bumped after journaled changes so Activity reloads its cached timeline off SwiftUI's render pass.
    @Published var activityRevision = 0 {
        didSet { refreshActivityCache() }
    }
    @Published private(set) var cachedActivityEvents: [ActivityEvent] = []
    @Published private(set) var unfinishedRemovalTransactions: [RemovalTransaction] = []
    var activityRestoreTask: Task<Void, Never>?
    var detectionTask: Task<(InstallEnvironment, AppInventoryResult), Error>?
    var catalogRefreshTask: Task<Void, Never>?
    var reviewTask: Task<Void, Never>?

    init() {
        if let path = settings.scanFolders.first { selectedFolder = URL(fileURLWithPath: path) }
        refreshCapacity()
        applyAppearance()
        reconcileUnfinishedTransactions()
        preserveUnreadableJournals()
        preserveUnreadablePrivacyJournal()
        installJournal = InstallJournal.load(from: AppPaths.installJournal)
        loadInterruptedOperations()
        refreshActivityCache()
        scanSummary = StoredScanSummary.load(from: AppPaths.scanSummary)
        previousScanSummary = StoredScanSummary.load(from: AppPaths.previousScanSummary)
        updateSummary = UpdateCheckSummary.load(from: AppPaths.updateSummary)
        isInitializing = false
        #if VIPER_UI_TESTING
        UITestEnvironment.configurePresentation(self)
        #endif
        if settings.settingsWereReset {
            notice = "Your saved settings couldn’t be read, so defaults were restored. Nothing else was changed."
        }
        probeFullDiskAccess()
        observeAppUsage()
    }

    /// Launch and activation events feed the memory feature's usage history. No timers, no polling.
    private func observeAppUsage() {
        guard AppEnvironment.current.systemIntegration else { return }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier else { return }
            Task { @MainActor in
                self?.usageHistory.recordLaunch(id)
                self?.scheduleUsageHistorySave()
            }
        }
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier else { return }
            Task { @MainActor in
                self?.usageHistory.recordActivation(id)
                self?.scheduleUsageHistorySave()
            }
        }
    }

    /// Usage history is a cache: it writes at most once every 30 seconds and once on quit.
    private func scheduleUsageHistorySave() {
        guard usageHistorySaveTask == nil else { return }
        usageHistorySaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard let self, !Task.isCancelled else { return }
            usageHistorySaveTask = nil
            try? usageHistory.save(to: AppPaths.appUsage)
        }
    }

    /// Flushes any pending usage history; called on terminate via cancelWork.
    func saveUsageHistoryNow() {
        usageHistorySaveTask?.cancel()
        usageHistorySaveTask = nil
        try? usageHistory.save(to: AppPaths.appUsage)
    }

    /// Reads a folder macOS only exposes with Full Disk Access; the result is informational, never used to change behavior.
    private func probeFullDiskAccess() {
        guard AppEnvironment.current.systemIntegration else { return }
        Task.detached(priority: .utility) {
            let probe = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.apple.TCC")
            let granted = (try? FileManager.default.contentsOfDirectory(atPath: probe.path)) != nil
            await MainActor.run { self.fullDiskAccess = granted }
        }
    }

    /// Viper's interface is designed dark-only, so AppKit chrome (alerts, popovers, menus) is kept dark to match.
    func applyAppearance() {
        guard AppEnvironment.current.systemIntegration else { return }
        Palette.activate(settings.theme)
        let appearance = NSAppearance(named: .darkAqua)
        NSApplication.shared.appearance = appearance
        for window in NSApplication.shared.windows { window.appearance = appearance }
    }

    /// Scans a subfolder from the current results. The folder is remembered with the other saved scan locations.
    func lookInside(_ url: URL) {
        guard !scanning else { return }
        let path = url.standardizedFileURL.path
        if !settings.scanFolders.contains(path) { settings.scanFolders.append(path) }
        selectFolder(url)
        startScan()
    }

    func selectFolder(_ url: URL) {
        guard !scanning else { return }
        let changed = StorageScanner.canonicalPath(of: selectedFolder) != StorageScanner.canonicalPath(of: url)
        if changed {
            duplicateWork?.cancel()
            duplicateSearch = DuplicateSearchState()
            storageSelection = []
            storageCleanup = CleanupState()
            invalidateMacScanStorage(for: url)
        }
        selectedFolder = url
        scan = nil
        scanMessage = nil
        refreshCapacity()
    }

    func addFolder(exclusion: Bool) {
        guard !scanning else { return }
        let panel = NSOpenPanel()
        panel.title = exclusion ? "Exclude a folder from storage scans" : "Add a scan folder"
        panel.prompt = exclusion ? "Exclude folder" : "Add folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK {
            for url in panel.urls {
                let path = url.standardizedFileURL.path
                if exclusion {
                    if !settings.excludedFolders.contains(path) { settings.excludedFolders.append(path) }
                } else if !settings.scanFolders.contains(path) { settings.scanFolders.append(path) }
            }
            if !exclusion, let first = panel.urls.first { selectFolder(first.standardizedFileURL) }
        }
    }

    func removeFolder(_ path: String, exclusion: Bool) {
        guard !scanning else { return }
        if exclusion { settings.excludedFolders.removeAll { $0 == path } }
        else {
            let removedCanonical = StorageScanner.canonicalPath(of: URL(fileURLWithPath: path))
            let wasSelected = selectedFolder.path == path
                || StorageScanner.canonicalPath(of: selectedFolder) == removedCanonical
            settings.scanFolders.removeAll { $0 == path }
            if wasSelected {
                if let next = settings.scanFolders.first {
                    selectFolder(URL(fileURLWithPath: next))
                } else {
                    selectFolder(AppEnvironment.current.homeDirectory)
                    scanMessage = "Choose a saved folder or add a new one to scan."
                }
            }
        }
    }

    func refreshCapacity() {
        guard AppEnvironment.current.systemIntegration else { return }
        do {
            let fresh = try VolumeCapacity.read(at: selectedFolder)
            if fresh != capacity { capacity = fresh }
            if capacityError != nil { capacityError = nil }
        } catch {
            capacity = nil
            capacityError = "Storage capacity is unavailable for this location. Try another folder."
        }
    }

    func chooseFolder() {
        guard !scanning else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose a folder to analyse"
        panel.prompt = "Choose folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = selectedFolder
        if panel.runModal() == .OK, let url = panel.url {
            let standardized = url.standardizedFileURL
            if !settings.scanFolders.contains(standardized.path) { settings.scanFolders.append(standardized.path) }
            selectFolder(standardized)
        }
    }

    func startScan(macScanToken: UUID? = nil) {
        guard operations.blocker(for: .storageScan) == nil else {
            settleMacScan(.storage, token: macScanToken, .failed("A storage scan is already running."))
            return
        }
        guard settings.scanFolders.contains(selectedFolder.path) else {
            notice = "Choose a folder before scanning. You can manage saved locations in Settings."
            settleMacScan(.storage, token: macScanToken, .failed("Choose a folder before scanning storage."))
            return
        }
        guard !settings.excludedFolders.contains(where: { selectedFolder.path == $0 || selectedFolder.path.hasPrefix($0 + "/") }) else {
            notice = "This folder is excluded in Settings. Remove that exclusion or choose another folder."
            settleMacScan(.storage, token: macScanToken, .failed("This folder is excluded in Settings."))
            return
        }
        startOperation(.storageScan)
        scan = nil
        storageSelection = []
        storageCleanup = CleanupState()
        progress = nil
        scanMessage = nil
        let root = selectedFolder
        let exclusions = settings.excludedFolders.map { URL(fileURLWithPath: $0) }
        let includeHidden = settings.includeHiddenFiles
        let largestFileLimit = settings.storageResultLimit
        let progressHandler: @Sendable (ScanProgress) async -> Void = { [weak self] update in
            await self?.receiveProgress(update)
        }
        let scanStorage = AppEnvironment.current.scanStorage
        let task = Task.detached(priority: .utility) {
            try await scanStorage(root, exclusions, includeHidden, largestFileLimit, progressHandler)
        }
        scanTask = task
        Task {
            do {
                let result = try await task.value
                if StorageScanner.canonicalPath(of: result.root) == StorageScanner.canonicalPath(of: selectedFolder) {
                    scan = result
                    let summary = result.summary
                    // Keep the previous same-root scan so Overview can compare folder growth.
                    if let previous = scanSummary, previous.root == summary.root {
                        try? previous.save(to: AppPaths.previousScanSummary)
                        previousScanSummary = previous
                    }
                    scanSummary = summary
                    try? summary.save(to: AppPaths.scanSummary)
                    scanMessage = "Scan finished. Your files have not been changed."
                    settleMacScan(.storage, token: macScanToken, .finished, storage: MacScanConsolidator.storageSlice(result))
                } else {
                    scanMessage = "The folder changed before this scan finished. Scan the current folder to review it."
                    settleMacScan(.storage, token: macScanToken, .cancelled("Storage scan cancelled because the folder changed. No files were changed."))
                }
            } catch is CancellationError {
                scanMessage = "Scan cancelled. No files were changed. Start another scan whenever you’re ready."
                settleMacScan(.storage, token: macScanToken, .cancelled("Storage scan cancelled. No files were changed."))
            } catch {
                scanMessage = "This folder could not be scanned. Check access in System Settings or choose a different folder."
                settleMacScan(.storage, token: macScanToken, .failed("This folder could not be scanned. Check access in System Settings or choose a different folder."))
            }
            endOperation(.storageScan)
            progress = nil
            scanTask = nil
            refreshCapacity()
        }
    }

    private func receiveProgress(_ value: ScanProgress) { progress = value }
    func cancelScan() { scanTask?.cancel() }

    func loadApplications(includeCommandLineTools: Bool = true) {
        if let blocker = operations.blocker(for: .appInventory) {
            if blocker != .appInventory {
                inventoryMessage = "Applications will be listed after \(blocker.activityName) finishes."
            }
            return
        }
        guard startOperation(.appInventory) else { return }
        inventoryMessage = nil
        let env = AppEnvironment.current
        let task = Task.detached(priority: .utility) { try env.readApplications() }
        inventoryTask = task
        Task {
            defer {
                inventoryTask = nil
                endOperation(.appInventory)
            }
            do { inventory = try await task.value }
            catch is CancellationError { inventoryMessage = "App search cancelled." }
            catch { inventoryMessage = "Viper couldn’t read your application folders. Try refreshing the list." }
        }
        if includeCommandLineTools {
            loadCommandLineTools()
        }
    }

    /// Lists Homebrew and global npm tools alongside apps. Read-only; waits for package installs so it never races them.
    func loadCommandLineTools() {
        if let blocker = operations.blocker(for: .commandLineInventory) {
            if blocker != .commandLineInventory {
                commandLineMessage = "Command-line tools will be listed after the current installs finish. Refresh then."
            }
            return
        }
        guard startOperation(.commandLineInventory) else { return }
        commandLineMessage = nil
        let env = AppEnvironment.current
        let task = Task.detached(priority: .utility) { try await env.commandLineTools() }
        commandLineTask = task
        Task {
            defer {
                commandLineTask = nil
                endOperation(.commandLineInventory)
            }
            do { commandLine = try await task.value }
            catch is CancellationError { commandLineMessage = "Command-line tool search cancelled." }
            catch { commandLineMessage = "Viper couldn’t read Homebrew or npm packages. Try refreshing the list." }
        }
    }

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    /// Opens the app so its own updater can run. Viper does not download the Sparkle enclosure.
    func openAppUpdater(_ app: URL) {
        let bundle = app.standardizedFileURL
        guard bundle.pathExtension.lowercased() == "app" else { return }
        NSWorkspace.shared.open(bundle)
    }

    func quickLook(_ url: URL) { StorageQuickLook.present(url) }

    /// Remembers a file so later storage reviews do not offer it. The file stays where it is.
    func keepStorageFile(_ file: StorageFile) {
        let path = file.url.path
        guard !settings.keptFiles.contains(path) else { return }
        guard settings.keptFiles.count < 2_000 else {
            notice = "The kept-file list is full. Remove one in Settings before keeping another."
            return
        }
        settings.keptFiles.append(path)
        storageSelection.remove(path)
    }

    func releaseKeptFile(_ path: String) { settings.keptFiles.removeAll { $0 == path } }

    func resetKeptFiles() { settings.keptFiles.removeAll() }

    func openSettings(_ suffix: String) {
        guard let url = ExternalLink.systemSettings(suffix), NSWorkspace.shared.open(url) else {
            notice = "Open System Settings and choose Privacy & Security. This Mac did not accept the shortcut."
            return
        }
    }

    /// Live safety switch read from background work. Fails closed if Viper is going away.
    func reviewedChangesAreAllowed() -> Bool {
        settings.allowReviewedChanges && settings.preservedJournals.isEmpty
    }

    func openExternal(_ address: String) {
        guard let url = ExternalLink.webOrAppStore(address), NSWorkspace.shared.open(url) else {
            notice = "This link couldn’t be opened. Viper only opens secure web and App Store links."
            return
        }
    }

    /// Returns folders, exclusions, and safety mode to defaults without forgetting an unreadable journal.
    func resetSettings() {
        guard operations.blocker(for: .resetSettings) == nil else {
            notice = "Wait for the current scan or change to finish before resetting settings."
            return
        }
        let preserved = settings.preservedJournals
        let acknowledged = settings.acknowledgedInterruptedRemovals
        let dismissed = settings.dismissedInterruptedRemovals
        settings = AppSettings()
        settings.preservedJournals = preserved
        settings.acknowledgedInterruptedRemovals = acknowledged
        settings.dismissedInterruptedRemovals = dismissed
        storageSelection = []
        storageCleanup = CleanupState()
        refreshActivityCache()
        if let path = settings.scanFolders.first { selectFolder(URL(fileURLWithPath: path)) }
        else { selectFolder(AppEnvironment.current.homeDirectory) }
    }

    func checkUpdates(macScanToken: UUID? = nil) {
        guard !checkingUpdates else {
            settleMacScan(.updates, token: macScanToken, .failed("An update check is already running."))
            return
        }
        if let blocker = operations.blocker(for: .updateCheck) {
            if macScanToken == nil { notice = "Wait for \(blocker.activityName) to finish first." }
            settleMacScan(.updates, token: macScanToken, .failed("Wait for \(blocker.activityName) to finish, then retry this check."))
            return
        }
        guard settings.checkHomebrew || settings.checkNpm || settings.checkAppStore || settings.checkAppUpdaters else {
            if macScanToken == nil { notice = "Enable at least one update source in Settings." }
            settleMacScan(.updates, token: macScanToken, .failed("Enable at least one update source in Settings."))
            return
        }
        updateQueue.removeAll { $0.state.isFinished }
        updateSelection = nil
        updateReport = UpdateReport()
        updateMessage = nil
        updateSourcePhases = [:]
        for source in UpdateSource.allCases where updateSourceEnabled(source) { updateSourcePhases[source] = .waiting }
        runUpdateCheck(retrying: nil, macScanToken: macScanToken)
    }

    /// Rechecks only the targets that failed last time; successful results and queued updates stay as they are.
    func retryFailedUpdateChecks() {
        guard !checkingUpdates else { return }
        if let blocker = operations.blocker(for: .updateCheck) {
            notice = "Wait for \(blocker.activityName) to finish first."
            return
        }
        guard !updating else { return }
        guard settings.checkHomebrew || settings.checkNpm || settings.checkAppStore || settings.checkAppUpdaters else {
            notice = "Enable at least one update source in Settings."
            return
        }
        let retrying = retryableUpdateTargets
        guard !retrying.isEmpty else { return }
        updateMessage = nil
        updateSourcePhases = [:]
        for source in Set(retrying.map(\.source)) { updateSourcePhases[source] = .waiting }
        runUpdateCheck(retrying: retrying)
    }

    /// Failed targets from sources that are still enabled; disabled sources would be skipped by the checker.
    var retryableUpdateTargets: Set<UpdateCheckTarget> {
        (updateReport?.failedTargets ?? []).filter { updateSourceEnabled($0.source) }
    }

    func updateSourceEnabled(_ source: UpdateSource) -> Bool {
        switch source {
        case .homebrew: return settings.checkHomebrew
        case .npm: return settings.checkNpm
        case .appStore: return settings.checkAppStore
        case .appUpdater: return settings.checkAppUpdaters
        }
    }

    /// Streams each finished target into updateReport; the task resolves with the not-covered list once every lane settles.
    private func runUpdateCheck(retrying: Set<UpdateCheckTarget>?, macScanToken: UUID? = nil) {
        startOperation(.updateCheck)
        let sources = settings
        let env = AppEnvironment.current
        let task = Task.detached(priority: .utility) {
            let applications = try env.readApplications().applications
            try await env.checkUpdates(sources.checkHomebrew, sources.checkNpm, sources.checkAppStore, sources.checkAppUpdaters, applications, retrying) { event in
                await self.receiveUpdateCheckEvent(event)
            }
            return env.notCovered(applications)
        }
        updateCheckTask = task
        Task {
            let slice = { self.updateReport.map(MacScanConsolidator.updateSlice) }
            do {
                let notCovered = try await task.value
                updateReport?.notCovered = notCovered
                updateReport?.checkedAt = Date()
                if let report = updateReport {
                    let summary = UpdateCheckSummary(report: report, ignored: settings.ignoredUpdates)
                    updateSummary = summary
                    try? summary.save(to: AppPaths.updateSummary)
                }
                settleMacScan(.updates, token: macScanToken, .finished, updates: slice())
            }
            catch is CancellationError {
                updateMessage = "Check cancelled. Partial results are shown; sources that didn’t finish are marked unknown and can be retried. No software was updated."
                settleMacScan(.updates, token: macScanToken, .cancelled("Update check cancelled. Partial results stay visible; sources that didn’t finish are unknown. No software was updated."), updates: slice())
            }
            catch {
                updateMessage = (error as? LocalizedError)?.errorDescription ?? "Update checking failed. Your software has not been changed."
                settleMacScan(.updates, token: macScanToken, .failed(updateMessage ?? "Update checking failed. Your software has not been changed."), updates: slice())
            }
            updateCheckTask = nil
            endOperation(.updateCheck)
        }
    }

    private func receiveUpdateCheckEvent(_ event: UpdateCheckEvent) {
        switch event {
        case .progress(let source, let message): updateSourcePhases[source] = .checking(message)
        case .result(let batch): updateReport?.merge(batch)
        case .sourceFinished(let source): updateSourcePhases[source] = .finished
        }
    }
    func cancelUpdateCheck() { updateCheckTask?.cancel() }

    /// Reloads cached activity and interrupted-transaction state outside SwiftUI's render pass.
    func refreshActivityCache() {
        let removals = RemovalJournal.load(from: AppPaths.removalJournal)
        let memory = MemoryJournal.load(from: AppPaths.memoryJournal)
        let privacy = PrivacyJournal.load(from: AppPaths.privacyJournal)
        let transactions = RemovalTransactionJournal.load(from: AppPaths.removalTransactions)
        let packages = PackageOperationJournal.load(from: AppPaths.packageOperations)
        let dismissed = settings.dismissedInterruptedRemovals
        let committed = Set(removals.map(\.id))
        let activeTransactions = transactions.filter { !committed.contains($0.id) && !dismissed.contains($0.id.uuidString) }
        unfinishedRemovalTransactions = activeTransactions.filter { $0.state == .inProgress }
        cachedActivityEvents = ActivityTimeline.events(
            installs: installJournal,
            removals: removals,
            memory: memory,
            privacy: privacy,
            unfinishedRemovals: activeTransactions,
            unfinishedPackages: packages
        )
    }

    /// Cancels scans and checks. Installs, updates, and removals in progress finish first; see AppDelegate.applicationShouldTerminate.
    func cancelWork() {
        cleanupTasks.values.forEach { $0.cancel() }
        memoryScanTask?.cancel()
        memoryRefreshTask?.cancel()
        memoryRefreshTask = nil
        systemReadTask?.cancel()
        saveUsageHistoryNow()
        scanTask?.cancel(); inventoryTask?.cancel(); commandLineTask?.cancel(); updateCheckTask?.cancel(); duplicateWork?.cancel()
        startupTask?.cancel()
        appSizeTask?.cancel()
        if uninstallSession?.phase == .scanning { uninstallTask?.cancel() }
        detectionTask?.cancel(); catalogRefreshTask?.cancel(); reviewTask?.cancel(); recoveryVerifyTask?.cancel()
    }
}

func bytes(_ count: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
}
