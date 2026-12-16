import Foundation
import AppKit
import ViperCore

/// Everything AppModel reaches outside the process. Tests swap `current` before creating an AppModel.
struct AppEnvironment {
    /// live: ~/Library/Application Support/Viper
    var supportDirectory: URL
    /// live: ~/Library/Caches/Viper
    var cachesDirectory: URL
    /// live: .standard
    var defaults: UserDefaults
    /// false skips applyAppearance/NSApplication, probeFullDiskAccess, observeAppUsage, refreshCapacity
    var systemIntegration = true
    var homeDirectory = FileManager.default.homeDirectoryForCurrentUser
    var temporaryDirectory = FileManager.default.temporaryDirectory
    var runningApplications: @MainActor () -> [NSRunningApplication] = { NSWorkspace.shared.runningApplications }
    var isKnownApplication: @Sendable (String) -> Bool = { identifier in
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return false }
        return !url.path.contains("/.Trash/")
    }
    var trash: UninstallExecutor.Trasher = UninstallExecutor.systemTrash
    var trashApplication: UninstallExecutor.ApplicationTrasher = { try await ApplicationTrash.move($0) }
    var uninstallPackage: @Sendable (PackageUninstall) async -> PackageProvider.UninstallOutcome = { await PackageProvider.uninstall($0) }
    var homebrewPrefixes = UpdateChecker.brewExecutables().map { $0.deletingLastPathComponent().deletingLastPathComponent() }
    var resetPermissions: @Sendable (String) async -> Result<Void, CommandError> = { await PermissionReset.reset(bundleIdentifier: $0) }
    var readApplications: @Sendable () throws -> AppInventoryResult = { try AppInventory.read() }
    var commandLineTools: @Sendable () async throws -> CommandLineInventoryResult = { try await CommandLineInventory.read() }
    var checkUpdates: @Sendable (_ homebrew: Bool, _ npm: Bool, _ appStore: Bool, _ appUpdaters: Bool, _ applications: [InstalledApplication], _ retrying: Set<UpdateCheckTarget>?, _ events: @escaping @Sendable (UpdateCheckEvent) async -> Void) async throws -> Void = { try await UpdateChecker.check(homebrew: $0, npm: $1, appStore: $2, appUpdaters: $3, applications: $4, retrying: $5, events: $6) }
    var notCovered: @Sendable ([InstalledApplication]) -> [String] = { UpdateChecker.notCovered(applications: $0) }
    var upgrade: @Sendable (PackageUpgrade, ProgressHandler?) async -> (outcome: PackageProvider.UpgradeOutcome, log: String) = { await PackageProvider.upgrade($0, progress: $1) }
    var verifyRecovery: @Sendable (PackageOperation.Kind, PackageOperation.Item) async -> RecoveryStatus = { await PackageOperationRecovery.verify(kind: $0, item: $1) }
    var readSystem: @Sendable () async throws -> SystemSnapshot = { try await SystemReader.read() }
    var readStartupItems: @Sendable () async throws -> StartupReport = { try await StartupInventory.load() }
    var scanStorage: @Sendable (URL, [URL], Bool, Int, @escaping @Sendable (ScanProgress) async -> Void) async throws -> ScanResult = { root, excluded, hidden, limit, progress in
        try await StorageScanner.scan(root: root, excluding: excluded, includeHiddenFiles: hidden, largestFileLimit: limit, onProgress: progress)
    }
    var scanJunk: @Sendable (JunkScanner.Environment) async throws -> CleanupReport = { try JunkScanner.scan($0) }
    var scanLeftovers: @Sendable (URL, Set<String>, Set<String>, Bool, [String], @escaping @Sendable (String) -> Bool) async throws -> CleanupReport = { library, identifiers, groups, incomplete, unavailable, known in
        try LeftoverScanner.scan(library: library, installedIdentifiers: identifiers, installedApplicationGroups: groups, inventoryIncomplete: incomplete, unavailableApplicationFolders: unavailable, isKnownApp: known)
    }
    var copySystemReport: @MainActor (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static let live = AppEnvironment(
        supportDirectory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Viper", isDirectory: true),
        cachesDirectory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Viper", isDirectory: true),
        defaults: .standard
    )
    #if VIPER_UI_TESTING
    nonisolated(unsafe) static var current = UITestEnvironment.make()
    #else
    nonisolated(unsafe) static var current = live
    #endif
}
