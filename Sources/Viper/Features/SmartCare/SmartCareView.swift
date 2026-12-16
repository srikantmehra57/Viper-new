import SwiftUI
import ViperCore

/// The home screen brings together a scan, selectable findings and a specific action.
/// The technical, per-check report lives under "Scan details".
struct SmartCareView: View {
    @EnvironmentObject private var model: AppModel
    private let section = Page.overview
    @State private var updateReview: UpdateBatch?
    @State private var confirmedBatch: UpdateBatch?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SectionPage(page: .overview) {
            VStack(spacing: 0) {
                if !model.interruptedOperations.isEmpty {
                    RecoveryBanner().padding(.bottom, 12)
                }
                switch model.smartCareStage {
                case .idle: idle
                case .scanning: scanning
                case .results: results
                case .running: running
                case .done: done
                }
            }
            .animation(reduceMotion ? nil : Motion.smooth, value: model.smartCareStage)
        } details: {
            InterruptedOperationsCard()
            MacScanSection()
        }
        .sheet(item: $updateReview, onDismiss: {
            guard let batch = confirmedBatch else { return }
            confirmedBatch = nil
            model.runSmartCare(reviewedUpdates: batch.updates)
        }) { batch in
            UpdateReviewSheet(pending: batch.updates,
                              includesCleanup: model.smartCare.includeCleanup && !model.recommendedCleanupItems.isEmpty) {
                confirmedBatch = batch
            }
        }
    }

    // MARK: Stages

    private var idle: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)
            CapacityDial(capacity: model.capacity)
            HeroTitle(title: greeting, subtitle: "Check your Mac’s health and look for junk,\nlarge files and app updates.")
                .padding(.top, 10)
            Spacer(minLength: 32).frame(maxHeight: 44)
            LiftButton(title: "Scan my Mac") { model.startSmartCare() }
                .accessibilityLabel("Scan my Mac")
                .accessibilityIdentifier("overview.scanMac")
                .padding(.bottom, 18)
            Spacer(minLength: 12)
        }
    }

    private var scanning: some View {
        HeroStack(section: section, symbol: "magnifyingglass", active: true, progress: model.smartCareScanProgress,
                  title: "Scanning your Mac…", subtitle: "This usually takes under a minute.",
                  button: AnyView(BigActionButton(title: "Stop", role: .stop) { model.cancelMacScan() }
                    .accessibilityIdentifier("scan.cancelAll"))) {
            InfoCard(width: 400) {
                ForEach(Array(MacScanCheck.allCases.enumerated()), id: \.element) { index, check in
                    if index > 0 { InfoCardDivider() }
                    CheckProgressRow(title: friendlyName(check), icon: icon(check), state: rowState(check))
                        .accessibilityIdentifier("scan.status.\(check.rawValue)")
                }
            }
        } links: {
            EmptyView()
        }
    }

    @ViewBuilder private var results: some View {
        let review = model.macScanReview
        let hasWork = model.smartCareHasWork
        let clean = model.smartCare.includeCleanup && !model.recommendedCleanupItems.isEmpty
        let update = model.smartCare.includeUpdates && !model.smartCareUpdates.isEmpty
        VStack(spacing: 0) {
            Spacer(minLength: 6)
            HStack(spacing: 9) {
                if review.everyCheckFinished {
                    CompletionBadge(symbol: "checkmark", diameter: 30)
                } else {
                    CompletionBadge(symbol: "exclamationmark", diameter: 30, color: Palette.yellow)
                }
                Text(review.everyCheckFinished ? "Scan complete" : "Partial scan")
                    .font(.cardTitle).accessibilityAddTraits(.isHeader)
            }
            if clean && model.recommendedCleanupBytes > 0 {
                BigFigure(value: bytes(model.recommendedCleanupBytes), caption: "selected for cleanup")
                    .padding(.top, 12)
            }
            InfoCard {
                cleanupTile
                InfoCardDivider()
                updatesTile
                InfoCardDivider()
                healthTile(review)
                InfoCardDivider()
                spaceTile(review)
            }
            .padding(.top, 24)
            Text(clean ? "Selected cleanup files will move to the Trash."
                       : update ? "Viper will install the selected updates."
                                : "No changes selected. Open a row to review it.")
                .font(.copy).foregroundStyle(Palette.muted)
                .padding(.top, 16)
            Spacer(minLength: 24).frame(maxHeight: 48)
            if hasWork {
                BigActionButton(title: clean ? (update ? "Clean and update" : "Move to Trash") : "Install updates") {
                    if update { updateReview = UpdateBatch(updates: model.smartCareUpdates) }
                    else { model.runSmartCare() }
                }
                .accessibilityIdentifier("smartCare.run")
            } else {
                BigActionButton(title: "Done", role: .finish) { model.finishSmartCare() }
            }
            HStack(spacing: 10) {
                SecondaryAction(title: "Scan details", icon: "list.bullet") { model.toggleDetails(.overview) }
                SecondaryAction(title: "Scan again", icon: "arrow.clockwise") { model.startSmartCare() }
            }
            .padding(.top, 14)
            Spacer(minLength: 6)
        }
    }

    private var running: some View {
        HeroStack(section: section, symbol: "sparkles", active: true,
                  title: model.smartCare.step.isEmpty ? "Working…" : model.smartCare.step,
                  subtitle: runningDetail) {
            EmptyView()
        } links: {
            EmptyView()
        }
    }

    @ViewBuilder private var done: some View {
        let issues = model.cleanupSkippedCount + model.smartCareUpdateProblems
        HeroStack(section: section, symbol: issues > 0 ? "exclamationmark.triangle" : "checkmark",
                  title: issues > 0 ? "Some items need attention" : "All done", subtitle: doneSummary,
                  button: AnyView(BigActionButton(title: "Done", role: .finish) { model.finishSmartCare() }
                    .accessibilityIdentifier("smartCare.done"))) {
            if let capacity = model.capacity { CapacityPill(capacity: capacity) }
        } links: {
            if model.canPutBackCleanup {
                SecondaryAction(title: "Put cleaned files back", icon: "arrow.uturn.backward") { model.putBackRecentCleanup() }
                    .disabled(model.cleanupWorking)
            }
            SecondaryAction(title: "Open Trash", icon: "trash") { model.openTrash() }
        }
    }

    // MARK: Tiles

    private var cleanupTile: some View {
        let items = model.recommendedCleanupItems
        let finished = rowState(.junk) == .done && rowState(.leftovers) == .done
        return ResultTile(icon: "trash", title: "Cleanup",
                          value: items.isEmpty ? (finished ? "None selected" : "Incomplete") : bytes(model.recommendedCleanupBytes),
                          caption: !finished ? "Couldn’t finish checking." : items.isEmpty ? "Review caches and app leftovers." : "\(items.count) junk file\(items.count == 1 ? "" : "s") and leftovers",
                          included: items.isEmpty ? nil : $model.smartCare.includeCleanup,
                          review: { model.reveal(.leftovers) })
            .accessibilityIdentifier("scan.reclaimable")
    }

    private var updatesTile: some View {
        let updates = model.smartCareUpdates
        let names = updates.prefix(2).map(\.name).joined(separator: ", ")
        let more = updates.count > 2 ? " and \(updates.count - 2) more" : ""
        let complete = rowState(.updates) == .done && model.macScanReview.failedUpdateChecks == 0
        return ResultTile(icon: "arrow.down.circle", title: "Updates",
                          value: updates.isEmpty ? (complete ? (model.eligibleUpdates.isEmpty ? "No updates" : "None selected") : "Incomplete") : "\(updates.count) available",
                          caption: updates.isEmpty ? (complete ? "Review available sources and choices." : "Review sources in scan details.") : names + more,
                          included: updates.isEmpty ? nil : $model.smartCare.includeUpdates,
                          review: { model.reveal(.updates) })
            .accessibilityIdentifier("scan.updates")
    }

    private func healthTile(_ review: MacScanReview) -> some View {
        let concerns = review.systemConcerns
        let complete = rowState(.system) == .done
        return ResultTile(icon: "heart.text.square", title: "Health",
                          value: concerns.isEmpty ? (complete ? "Looks good" : "Incomplete") : "\(concerns.count) to check",
                          caption: concerns.first?.title ?? (complete ? "No problems spotted." : "Health check didn’t finish."),
                          reviewTitle: concerns.isEmpty ? "Details" : "Take a look",
                          review: { model.reveal(.system) })
    }

    private func spaceTile(_ review: MacScanReview) -> some View {
        let complete = rowState(.storage) == .done
        return ResultTile(icon: "internaldrive", title: "Large files",
                   value: review.storageOnlyCount == 0 ? (complete ? "Nothing big" : "Incomplete") : bytes(review.storageOnlyBytes),
                   caption: review.storageOnlyCount == 0 ? (complete ? "No large files stood out." : "Folder scan didn’t finish.") : "\(review.storageOnlyCount) big file\(review.storageOnlyCount == 1 ? "" : "s") you may not need",
                   reviewTitle: "Look through",
                   review: { model.reveal(.storage) })
    }

    // MARK: Text

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<18: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private var runningDetail: String {
        if model.cleanupWorking {
            let progress = model.junk.working ? model.junk.progress : model.leftovers.progress
            return progress.isEmpty ? "Moving items to the Trash…" : progress
        }
        if let current = model.updateQueue.first(where: { $0.state == .updating }) {
            return "Updating \(current.update.name)…"
        }
        return "Hang tight, this won’t take long."
    }

    private var doneSummary: String {
        var parts: [String] = []
        if model.cleanedCount > 0 { parts.append("Moved \(bytes(model.cleanedBytes)) to the Trash") }
        let updated = model.smartCareUpdatedCount
        if updated > 0 { parts.append("updated \(updated) app\(updated == 1 ? "" : "s")") }
        var text = parts.isEmpty ? "No changes were made." : parts.joined(separator: " and ") + "."
        if let first = text.first, parts.count > 0 { text = first.uppercased() + text.dropFirst() }
        let skipped = model.cleanupSkippedCount + model.smartCareUpdateProblems
        if skipped > 0 {
            text += " \(skipped) item\(skipped == 1 ? " was" : "s were") skipped, cancelled or unsuccessful. See Activity for details."
        }
        return text
    }

    private func friendlyName(_ check: MacScanCheck) -> String {
        switch check {
        case .storage: return "Looking for large files"
        case .junk: return "Finding junk"
        case .leftovers: return "Finding app leftovers"
        case .updates: return "Checking for updates"
        case .system: return "Checking health"
        }
    }

    private func icon(_ check: MacScanCheck) -> String {
        switch check {
        case .storage: return "internaldrive"
        case .junk: return "trash"
        case .leftovers: return "shippingbox"
        case .updates: return "arrow.down.circle"
        case .system: return "heart.text.square"
        }
    }

    private func rowState(_ check: MacScanCheck) -> CheckProgressRow.State {
        switch model.macScan.phases[check] ?? .waiting {
        case .waiting: return .waiting
        case .running: return .running
        case .finished: return .done
        case .failed, .cancelled: return .problem
        }
    }
}

/// Disk space at a glance: a slim bar and one line of text.
struct CapacityPill: View {
    let capacity: VolumeCapacity

    var body: some View {
        let used = capacity.totalBytes > 0 ? Double(capacity.usedBytes) / Double(capacity.totalBytes) : 0
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "internaldrive").font(.system(size: 11, weight: .semibold))
                Text("\(bytes(capacity.availableBytes)) free of \(bytes(capacity.totalBytes))")
                    .font(.switzer(size: 12, weight: .medium))
            }
            .foregroundStyle(Palette.muted)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule().fill(used > 0.9 ? Palette.yellow : Color.white.opacity(0.85))
                        .frame(width: max(4, geometry.size.width * used))
                }
            }
            .frame(width: 200, height: 3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(bytes(capacity.availableBytes)) free of \(bytes(capacity.totalBytes))")
    }
}

/// A single line asking the person to look at unfinished work from a previous run.
struct RecoveryBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Palette.yellow).frame(width: 6, height: 6)
            Text("An earlier install or update didn’t finish.").font(.copy)
            Spacer(minLength: 8)
            SecondaryAction(title: "Review") { model.reveal(.overview) }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: 560)
        .noticeBackground(Palette.yellow)
    }
}
