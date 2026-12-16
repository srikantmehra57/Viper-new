import Foundation
import ViperCore

/// One Scan my Mac pass. Slices are captured when each check settles, so an older page result cannot masquerade as this pass.
struct MacScanSession {
    var generation: UUID?
    var phases: [MacScanCheck: MacScanPhase] = [:]
    var storage: MacScanConsolidator.StorageSlice?
    var junk: MacScanConsolidator.CleanupSlice?
    var leftovers: MacScanConsolidator.CleanupSlice?
    var updates: MacScanConsolidator.UpdateSlice?
    var updateOffers: Set<String> = []
    var system: MacScanConsolidator.SystemSlice?

    var isRunning: Bool { generation != nil && phases.values.contains { !$0.isSettled } }

    static func fresh() -> Self {
        var session = Self(generation: UUID())
        for check in MacScanCheck.allCases { session.phases[check] = .waiting }
        return session
    }
}

extension AppModel {
    var macScanReview: MacScanReview {
        MacScanConsolidator.review(phases: macScan.phases, storage: macScan.storage, junk: macScan.junk, leftovers: macScan.leftovers, updates: macScan.updates, system: macScan.system)
    }

    /// Starts every check that can start. A check that is blocked or fails is recorded on its own and does not stop the others.
    func startMacScan() {
        guard !macScan.isRunning else {
            notice = "Scan my Mac is already running. You can cancel any check without stopping the others."
            page = .overview
            return
        }
        macScanTokens = [:]
        macScan = .fresh()
        page = .overview
        for check in MacScanCheck.allCases { beginMacScan(check) }
    }

    func cancelMacScan() {
        for check in MacScanCheck.allCases { cancelMacScan(check) }
    }

    func cancelMacScan(_ check: MacScanCheck) {
        guard macScan.generation != nil, macScan.phases[check]?.isSettled == false else { return }
        switch check {
        case .storage: cancelScan()
        case .junk: cancelCleanupScan(.junk)
        case .leftovers: cancelCleanupScan(.leftovers)
        case .updates: cancelUpdateCheck()
        case .system: cancelSystemReading()
        }
    }

    /// Runs one settled check again. The other checks keep the results they already recorded.
    func retryMacScan(_ check: MacScanCheck) {
        guard macScan.generation != nil, macScan.phases[check]?.isSettled == true else { return }
        beginMacScan(check)
    }

    /// Opens the existing review for a check. This does not select items or start a change.
    func openMacScanReview(_ check: MacScanCheck) {
        switch check {
        case .junk:
            requestedCleanupTab = .junk
            page = .leftovers
        case .leftovers:
            requestedCleanupTab = .leftovers
            page = .leftovers
        case .storage: page = .storage
        case .updates: page = .updates
        case .system: page = .system
        }
    }

    func beginMacScan(_ check: MacScanCheck) {
        let token = UUID()
        macScanTokens[check] = token
        switch check {
        case .storage: macScan.storage = nil
        case .junk: macScan.junk = nil
        case .leftovers: macScan.leftovers = nil
        case .updates: macScan.updates = nil; macScan.updateOffers = []
        case .system: macScan.system = nil
        }
        macScan.phases[check] = .running
        switch check {
        case .storage: startScan(macScanToken: token)
        case .junk: scanCleanup(.junk, macScanToken: token)
        case .leftovers: scanCleanup(.leftovers, macScanToken: token)
        case .updates: checkUpdates(macScanToken: token)
        case .system: refreshSystem(macScanToken: token)
        }
    }

    /// Clears a prior folder's storage slice when the user selects another folder outside a live pass.
    func invalidateMacScanStorage(for newFolder: URL) {
        guard macScan.generation != nil else { return }
        macScan.storage = nil
        if macScan.phases[.storage]?.isSettled == true {
            macScan.phases[.storage] = .cancelled("Selected folder changed to \(newFolder.lastPathComponent). Retry this check to scan it.")
        }
    }

    /// Records a check for the pass that started it. A late result from an older attempt is ignored.
    func settleMacScan(_ check: MacScanCheck, token: UUID?, _ phase: MacScanPhase,
                       storage: MacScanConsolidator.StorageSlice? = nil, junk: MacScanConsolidator.CleanupSlice? = nil,
                       leftovers: MacScanConsolidator.CleanupSlice? = nil, updates: MacScanConsolidator.UpdateSlice? = nil,
                       system: MacScanConsolidator.SystemSlice? = nil) {
        guard let token, macScanTokens[check] == token else { return }
        macScanTokens[check] = nil
        macScan.phases[check] = phase
        if let storage { macScan.storage = storage }
        if let junk { macScan.junk = junk }
        if let leftovers { macScan.leftovers = leftovers }
        if let updates { macScan.updates = updates }
        if check == .updates, phase == .finished {
            let failed = updateReport?.failedTargets ?? []
            macScan.updateOffers = Set((updateReport?.updates ?? []).filter { offer in
                guard let target = offer.checkTarget else { return false }
                return !failed.contains(target)
            }.map(\.ignoreKey))
        }
        if let system { macScan.system = system }
    }
}
