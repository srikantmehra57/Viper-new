import SwiftUI
import ViperCore

/// Scan my Mac's checks and combined review, shown on Overview once a pass has started.
/// Changing anything still happens on that check's own review.
struct MacScanSection: View {
    @EnvironmentObject private var model: AppModel

    private var session: MacScanSession { model.macScan }
    private var review: MacScanReview { model.macScanReview }

    var body: some View {
        if session.generation != nil {
            PageHeading("Scan details", subtitle: "Each check can finish, fail, or be cancelled separately. Overlapping files count once.")
            VStack(alignment: .leading, spacing: PageMetrics.sectionSpacing) {
                checks
                if review.everyCheckSettled || !review.items.isEmpty || review.confirmedUpdates > 0 || !review.systemConcerns.isEmpty {
                    summary
                }
                if !review.notes.isEmpty { coverage }
            }
        }
    }

    private var checks: some View {
        ListCard {
            ForEach(MacScanCheck.allCases) { check in
                checkRow(check)
            }
        }
    }

    private func checkRow(_ check: MacScanCheck) -> some View {
        let phase = review.phases[check] ?? .waiting
        return HStack(alignment: .center, spacing: 12) {
            RowGlyph(symbol: symbol(for: phase), size: 32, tint: color(for: phase))
            VStack(alignment: .leading, spacing: 3) {
                Text(check.title).font(.rowTitle)
                if check == .storage, case .running = phase {
                    MacScanStorageRunningDetail(progress: model.scanProgress, selectedFolder: model.selectedFolder)
                        .accessibilityIdentifier("scan.status.\(check.rawValue)")
                } else {
                    Text(detail(for: check, phase: phase))
                        .font(.smallText).foregroundStyle(Palette.muted).lineLimit(2)
                        .accessibilityIdentifier("scan.status.\(check.rawValue)")
                }
            }
            Spacer(minLength: 8)
            if !phase.isSettled {
                Button("Cancel") { model.cancelMacScan(check) }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .accessibilityIdentifier("scan.cancel.\(check.rawValue)")
            } else if case .failed = phase {
                Button("Retry") { model.retryMacScan(check) }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .accessibilityIdentifier("scan.retry.\(check.rawValue)")
            } else if case .cancelled = phase {
                Button("Retry") { model.retryMacScan(check) }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .accessibilityIdentifier("scan.retry.\(check.rawValue)")
            }
        }
        .listRow()
        .accessibilityElement(children: .contain)
    }

    private var summary: some View {
        Card {
            Text(review.everyCheckFinished ? "Review" : "Review so far").font(.cardTitle).tracking(-0.3)
                .accessibilityAddTraits(.isHeader)
            Text(headline)
                .font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(bytes(review.reclaimableBytes)).font(.switzer(size: 28, weight: .medium)).tracking(-0.6)
                    .accessibilityIdentifier("scan.reclaimable")
                Text("in \(review.items.count) file\(review.items.count == 1 ? "" : "s") you can review")
                    .font(.captionText).foregroundStyle(Palette.muted)
            }
            if review.overlapCount > 0 {
                Text("\(review.overlapCount) item\(review.overlapCount == 1 ? "" : "s") showed up in more than one check. That space is counted once.")
                    .font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("scan.overlap")
            }
            if review.storageOnlyCount > 0 {
                Text("\(review.storageOnlyCount) other large file\(review.storageOnlyCount == 1 ? "" : "s") (\(bytes(review.storageOnlyBytes))) stay on Storage and are not added to this total.")
                    .font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            if updatesVisible {
                Text(updateLine).font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("scan.updates")
            }
            if !review.systemConcerns.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(review.systemConcerns) { concern in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(concern.title).font(.rowTitle)
                            Text(concern.detail).font(.smallText).foregroundStyle(Palette.muted)
                        }
                    }
                }
            }
            FlowLayout() {
                reviewLink(.junk, title: "Review junk")
                reviewLink(.leftovers, title: "Review leftovers")
                reviewLink(.storage, title: "Review storage")
                reviewLink(.updates, title: "Review updates")
                reviewLink(.system, title: "Open system")
            }
        }
    }

    private var coverage: some View {
        Card {
            Text("Coverage").font(.cardTitle).tracking(-0.3).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("scan.coverage")
            ForEach(review.notes) { note in
                HStack(alignment: .top, spacing: 8) {
                    Text(note.check.title).font(.switzer(size: 11, weight: .semibold)).foregroundStyle(Palette.yellow).frame(width: 92, alignment: .leading)
                    Text(note.text).font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func reviewLink(_ check: MacScanCheck, title: String) -> some View {
        Button(title) {
            model.openMacScanReview(check)
            model.setDetails(model.page, expanded: true)
        }
            .buttonStyle(ViperButtonStyle(.secondary, compact: true))
            .disabled(review.phases[check]?.isSettled != true)
            .accessibilityIdentifier("scan.review.\(check.rawValue)")
    }

    private var headline: String {
        if session.isRunning { return "Finished checks are listed below. The ones still running are not treated as clear." }
        if review.everyCheckFinished, review.notes.isEmpty { return "All five checks finished. Your files and software have not been changed." }
        if review.everyCheckFinished { return "All five checks finished. Some coverage is incomplete, and nothing has been changed." }
        return "Some checks did not finish. What they could not see stays listed below. Nothing has been changed."
    }

    private var updatesVisible: Bool { review.phases[.updates]?.isSettled == true }

    private var updateLine: String {
        var parts = ["\(review.confirmedUpdates) confirmed update\(review.confirmedUpdates == 1 ? "" : "s")"]
        if review.catalogNotices > 0 {
            parts.append("\(review.catalogNotices) App Store catalog notice\(review.catalogNotices == 1 ? "" : "s"), not confirmed")
        }
        if review.updaterNotices > 0 {
            parts.append("\(review.updaterNotices) app updater notice\(review.updaterNotices == 1 ? "" : "s"), not downloaded")
        }
        return parts.joined(separator: " · ")
    }

    private func detail(for check: MacScanCheck, phase: MacScanPhase) -> String {
        switch phase {
        case .waiting: return "Waiting to start."
        case .running: return runningDetail(check)
        case .finished: return finishedDetail(check)
        case .failed(let reason), .cancelled(let reason): return reason
        }
    }

    private func runningDetail(_ check: MacScanCheck) -> String {
        switch check {
        case .storage:
            return "Reading \(model.selectedFolder.lastPathComponent)…"
        case .junk: return "Measuring caches, logs, and temporary files…"
        case .leftovers: return "Checking which apps still own these files…"
        case .updates:
            let finished = model.updateSourcePhases.values.filter { if case .finished = $0 { return true } else { return false } }.count
            let total = model.updateSourcePhases.count
            return total == 0 ? "Checking Homebrew, npm, and the App Store…" : "\(finished) of \(total) sources finished."
        case .system: return "Reading hardware and health…"
        }
    }

    private func finishedDetail(_ check: MacScanCheck) -> String {
        switch check {
        case .storage:
            guard let storage = session.storage else { return "Finished." }
            return "\(storage.fileCount.formatted()) files · \(bytes(storage.allocatedBytes)) in \(URL(fileURLWithPath: storage.root).lastPathComponent)"
        case .junk:
            let count = session.junk?.items.count ?? 0
            return "\(count) item\(count == 1 ? "" : "s") to review"
        case .leftovers:
            if session.leftovers?.inventoryIncomplete == true { return "Ownership could not be fully checked." }
            let count = session.leftovers?.items.count ?? 0
            return "\(count) item\(count == 1 ? "" : "s") to review"
        case .updates:
            return "\(review.confirmedUpdates) confirmed · \(review.catalogNotices) catalog notice\(review.catalogNotices == 1 ? "" : "s")"
        case .system:
            return review.systemConcerns.isEmpty ? "No measured concerns in this reading." : "\(review.systemConcerns.count) thing\(review.systemConcerns.count == 1 ? "" : "s") to look at"
        }
    }

    private func symbol(for phase: MacScanPhase) -> String {
        switch phase {
        case .waiting: return "circle"
        case .running: return "arrow.triangle.2.circlepath"
        case .finished: return "checkmark.circle"
        case .failed: return "exclamationmark.triangle"
        case .cancelled: return "minus.circle"
        }
    }

    private func color(for phase: MacScanPhase) -> Color {
        switch phase {
        case .waiting: return Palette.faint
        case .running: return Palette.blue
        case .finished: return Palette.mint
        case .failed: return Palette.yellow
        case .cancelled: return Palette.peach
        }
    }
}

private struct MacScanStorageRunningDetail: View {
    @ObservedObject var progress: ScanProgressModel
    let selectedFolder: URL

    var body: some View {
        let text: String = {
            if let current = progress.storage {
                return "\(current.files.formatted()) files · \(bytes(current.allocatedBytes)) · \(URL(fileURLWithPath: current.currentFolder).lastPathComponent)"
            }
            return "Reading \(selectedFolder.lastPathComponent)…"
        }()
        Text(text)
            .font(.smallText).foregroundStyle(Palette.muted).lineLimit(2)
    }
}
