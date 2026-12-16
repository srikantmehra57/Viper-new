import Foundation
import ViperCore

/// One Smart Care pass after its scan: which findings the person kept in, and where the run stands.
struct SmartCareRun {
    enum Phase: Equatable { case ready, running, finished }
    var phase: Phase = .ready
    var includeCleanup = true
    var includeUpdates = true
    /// Update ids this run queued, so the summary counts only its own work.
    var queuedUpdates: Set<String> = []
    var step = ""
}

enum SmartCareStage: Equatable { case idle, scanning, results, running, done }

extension AppModel {
    var smartCareStage: SmartCareStage {
        switch smartCare.phase {
        case .running: return .running
        case .finished: return .done
        case .ready:
            if macScan.isRunning { return .scanning }
            if macScan.generation != nil { return .results }
            return .idle
        }
    }

    /// Fraction of the scan's checks that have settled.
    var smartCareScanProgress: Double {
        let total = Double(MacScanCheck.allCases.count)
        let settled = Double(MacScanCheck.allCases.filter { macScan.phases[$0]?.isSettled == true }.count)
        return total == 0 ? 0 : settled / total
    }

    /// Junk and leftover items selected for cleaning, each path counted once.
    var recommendedCleanupItems: [RemovalItem] {
        var seen = Set<String>()
        return (junk.selectedItems + leftovers.selectedItems).filter { seen.insert($0.id).inserted }
    }

    var recommendedCleanupBytes: Int64 { recommendedCleanupItems.reduce(0) { $0 + ($1.size ?? 0) } }

    /// Confirmed updates that the run can install: not ignored, not already done or in progress.
    var eligibleUpdates: [AvailableUpdate] {
        (updateReport?.updates ?? []).filter { update in
            guard updateSourceEnabled(update.source), PackageUpgrade(update) != nil, !isIgnored(update) else { return false }
            switch updateState(for: update) {
            case .updated?, .alreadyCurrent?, .queued?, .updating?: return false
            default: return true
            }
        }
    }

    var smartCareUpdates: [AvailableUpdate] {
        guard macScan.phases[.updates] == .finished else { return [] }
        return eligibleUpdates.filter {
            macScan.updateOffers.contains($0.ignoreKey) && (updateSelection?.contains($0.ignoreKey) ?? true)
        }
    }

    var smartCareHasWork: Bool {
        (smartCare.includeCleanup && !recommendedCleanupItems.isEmpty) || (smartCare.includeUpdates && !smartCareUpdates.isEmpty)
    }

    func startSmartCare() {
        guard !macScan.isRunning, smartCare.phase != .running else { return }
        smartCare = SmartCareRun()
        startMacScan()
    }

    /// Cleans the kept-in junk and leftovers, then installs the kept-in updates. Every existing safety
    /// recheck still runs; this only chains the reviewed actions the separate pages already offer.
    func runSmartCare(reviewedUpdates: [AvailableUpdate]? = nil) {
        guard smartCareStage == .results else { return }
        let cleanup = smartCare.includeCleanup && !recommendedCleanupItems.isEmpty
        let updates = smartCare.includeUpdates ? (reviewedUpdates ?? smartCareUpdates) : []
        guard cleanup || !updates.isEmpty else { return }
        withChangeConsent { [weak self] in self?.performSmartCare(cleanup: cleanup, updates: updates) }
    }

    private func performSmartCare(cleanup: Bool, updates: [AvailableUpdate]) {
        guard !refuseUntilJournalReviewed() else { return }
        smartCare.phase = .running
        smartCare.queuedUpdates = Set(updates.map(\.id))
        let installUpdates: () -> Void = { [weak self] in
            guard let self, !quitting else { return }
            if !updates.isEmpty {
                smartCare.step = "Updating apps…"
                let eligible = Set(smartCareUpdates.map(\.ignoreKey))
                guard updates.allSatisfy({ eligible.contains($0.ignoreKey) }) else {
                    notice = "Available updates changed. Review the current results before continuing."
                    smartCare.phase = .ready
                    return
                }
                guard applyUpdates(updates) else {
                    smartCare.phase = .ready
                    return
                }
            }
            whenIdle([.update]) { [weak self] in
                self?.smartCare.step = ""
                self?.smartCare.phase = .finished
            }
        }
        if cleanup {
            smartCare.step = "Cleaning up…"
            cleanRecommended { [weak self] accepted in
                if accepted { installUpdates() }
                else { self?.smartCare.phase = .ready }
            }
        } else {
            installUpdates()
        }
    }

    /// Moves the selected junk, then the selected leftovers that junk did not already cover.
    func cleanRecommended(then done: @escaping (Bool) -> Void = { _ in }) {
        let junkIDs = Set(junk.selectedItems.map(\.id))
        if !junkIDs.isEmpty, !cleanSelected(.junk) { done(false); return }
        leftovers.selection.subtract(junkIDs)
        whenIdle([.cleanup]) { [weak self] in
            guard let self, !quitting else { return }
            if !leftovers.selection.isEmpty, !cleanSelected(.leftovers) { done(false); return }
            whenIdle([.cleanup]) { done(true) }
        }
    }

    /// Bytes this session moved to the Trash from junk and leftovers and has not put back.
    var cleanedBytes: Int64 {
        (junk.outcomes + leftovers.outcomes)
            .filter { $0.result.succeeded && !$0.restored }
            .reduce(0) { $0 + ($1.item.size ?? 0) }
    }

    var cleanedCount: Int { (junk.outcomes + leftovers.outcomes).filter { $0.result.succeeded && !$0.restored }.count }

    var cleanupSkippedCount: Int { (junk.outcomes + leftovers.outcomes).filter { !$0.result.succeeded }.count }

    var canPutBackCleanup: Bool { junk.canPutBack || leftovers.canPutBack }

    var cleanupWorking: Bool { junk.working || leftovers.working }

    func putBackRecentCleanup() {
        if junk.canPutBack { putBackCleanup(.junk) }
        whenIdle([.restore]) { [weak self] in
            guard let self, !quitting, leftovers.canPutBack else { return }
            putBackCleanup(.leftovers)
        }
    }

    var smartCareUpdatedCount: Int {
        updateQueue.filter { item in
            guard smartCare.queuedUpdates.contains(item.id) else { return false }
            if case .updated = item.state { return true }
            return false
        }.count
    }

    var smartCareUpdateProblems: Int {
        updateQueue.filter { item in
            guard smartCare.queuedUpdates.contains(item.id) else { return false }
            switch item.state {
            case .failed, .skipped, .cancelled: return true
            default: return false
            }
        }.count
    }

    /// Back to the welcome screen. Finished results are cleared so the next visit starts fresh.
    func finishSmartCare() {
        guard smartCare.phase != .running, !macScan.isRunning else { return }
        smartCare = SmartCareRun()
        macScan = MacScanSession()
        resetCleanupResults()
    }

    /// Clears junk and leftover reviews once their results have been seen.
    func resetCleanupResults() {
        guard !cleanupWorking, !junk.loading, !leftovers.loading else { return }
        junk = CleanupState()
        leftovers = CleanupState()
    }

    /// Both scans respect the automatic selection setting.
    func scanAllCleanup() {
        scanCleanup(.junk)
        scanCleanup(.leftovers)
    }
}
