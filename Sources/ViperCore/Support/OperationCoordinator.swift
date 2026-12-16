import Foundation

/// One unit of work Viper can be busy with. Read-only checks and mutating operations share one table,
/// so every "wait for X to finish" guard reads from the same rules instead of scattered flags.
public enum OperationKind: String, CaseIterable, Sendable {
    // Beginnable
    case storageScan, duplicateScan, systemCheck, junkScan, leftoverScan, updateCheck, installDetection, catalogRefresh, installReview, uninstallReview
    case appInventory, commandLineInventory, startupInventory, memoryScan
    case install, update, uninstall, cleanup, freeMemory, forceQuit, permissionReset, recoveryVerification, restore
    // Check-only (never begun): synchronous or untracked actions that must respect running work
    case resetSettings

    /// Used in notices: "Wait for <activityName> to finish first."
    public var activityName: String {
        switch self {
        case .storageScan: return "the storage scan"
        case .duplicateScan: return "the duplicate search"
        case .systemCheck: return "the system reading"
        case .junkScan: return "the junk scan"
        case .leftoverScan: return "the leftovers scan"
        case .updateCheck: return "the update check"
        case .installDetection: return "the install check"
        case .catalogRefresh: return "the catalog check"
        case .installReview: return "the install review"
        case .uninstallReview: return "the uninstall review"
        case .appInventory: return "the app search"
        case .commandLineInventory: return "the tool check"
        case .startupInventory: return "the login items reading"
        case .memoryScan: return "the memory scan"
        case .install: return "the current installs"
        case .update: return "the current updates"
        case .uninstall: return "the uninstall"
        case .cleanup: return "the cleanup"
        case .freeMemory: return "Viper to finish quitting apps"
        case .forceQuit: return "the force quit"
        case .permissionReset: return "the permission reset"
        case .recoveryVerification: return "the interrupted-run check"
        case .restore: return "the restore"
        case .resetSettings: return "the settings reset"
        }
    }
}

public struct OperationCoordinator: Equatable, Sendable {
    public private(set) var active: Set<OperationKind> = []
    public init() {}
    /// Fixtures only: production callers always go through begin/end.
    init(active: Set<OperationKind>) { self.active = active }

    public static let reads: Set<OperationKind> = [.updateCheck, .installDetection, .catalogRefresh, .installReview, .uninstallReview]
    public static let mutations: Set<OperationKind> = [.install, .update, .uninstall, .cleanup, .freeMemory, .forceQuit, .permissionReset, .restore]

    /// Active kinds that prevent `kind` from starting. Not necessarily symmetric.
    public static func blockers(for kind: OperationKind) -> Set<OperationKind> {
        switch kind {
        case .storageScan:
            return [.storageScan, .duplicateScan]
        case .duplicateScan:
            return [.duplicateScan, .storageScan]
        case .systemCheck:
            return [.systemCheck]
        case .junkScan:
            return [.junkScan, .cleanup, .uninstall, .resetSettings]
        case .leftoverScan:
            return [.leftoverScan, .cleanup, .uninstall, .resetSettings]
        case .appInventory:
            return [.appInventory, .uninstall, .resetSettings]
        case .commandLineInventory:
            return [.commandLineInventory, .install, .update, .uninstall, .resetSettings]
        case .startupInventory:
            return [.startupInventory, .resetSettings]
        case .memoryScan:
            return [.memoryScan, .freeMemory, .forceQuit, .resetSettings]
        case .updateCheck, .installDetection, .catalogRefresh, .installReview:
            return reads.union(mutations)
        case .uninstallReview:
            return mutations.union([.uninstallReview])
        case .install:
            return reads.union(mutations).union([.recoveryVerification, .commandLineInventory])
        case .update:
            // applyUpdates may add to a running queue, so an active update doesn't block itself.
            return reads.union(mutations).union([.recoveryVerification, .commandLineInventory]).subtracting([.update])
        case .uninstall:
            return reads.union(mutations).union([.recoveryVerification, .junkScan, .leftoverScan, .appInventory, .commandLineInventory])
        case .cleanup:
            return reads.union(mutations).union([.recoveryVerification, .junkScan, .leftoverScan])
        case .freeMemory:
            return reads.union(mutations).union([.recoveryVerification, .memoryScan])
        case .permissionReset:
            return reads.union(mutations).union([.recoveryVerification])
        case .forceQuit:
            return mutations.union([.recoveryVerification, .memoryScan])
        case .recoveryVerification:
            return mutations.union([.recoveryVerification])
        case .restore:
            return mutations.union([.recoveryVerification, .uninstallReview])
        case .resetSettings:
            return reads.union(mutations).union([
                .storageScan, .duplicateScan, .systemCheck,
                .junkScan, .leftoverScan, .appInventory, .commandLineInventory, .startupInventory, .memoryScan
            ])
        }
    }

    public func isActive(_ kind: OperationKind) -> Bool { active.contains(kind) }
    public func isIdle(_ kinds: Set<OperationKind>) -> Bool { active.isDisjoint(with: kinds) }

    /// First active blocker in OperationKind.allCases order; nil when `kind` may start.
    public func blocker(for kind: OperationKind) -> OperationKind? {
        OperationKind.allCases.first { active.contains($0) && Self.blockers(for: kind).contains($0) }
    }

    /// Starts `kind` when nothing blocks it. Re-beginning .update while it runs joins the queue and returns true;
    /// every other already-active kind returns false.
    @discardableResult
    public mutating func begin(_ kind: OperationKind) -> Bool {
        if active.contains(kind) { return kind == .update }
        guard blocker(for: kind) == nil else { return false }
        active.insert(kind)
        return true
    }

    public mutating func end(_ kind: OperationKind) { active.remove(kind) }
}
