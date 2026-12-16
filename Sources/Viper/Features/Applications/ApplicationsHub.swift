import SwiftUI
import ViperCore

/// Updates' face: one number and one Update all button. Per-package review lives in the details.
struct UpdatesHome: View {
    @EnvironmentObject private var model: AppModel
    private let section = Page.updates
    @State private var review: UpdateBatch?
    @State private var confirmedBatch: UpdateBatch?

    var body: some View {
        SectionPage(page: .updates) {
            Group {
                if model.updating { updating }
                else if model.checkingUpdates { checking }
                else if model.updateReport != nil { results }
                else { idle }
            }
        } details: {
            UpdatesView()
        }
        .sheet(item: $review, onDismiss: {
            guard let batch = confirmedBatch else { return }
            confirmedBatch = nil
            model.withChangeConsent { _ = model.applyUpdates(batch.updates) }
        }) { batch in
            UpdateReviewSheet(pending: batch.updates) {
                confirmedBatch = batch
            }
        }
    }

    private var idle: some View {
        HeroStack(section: section, symbol: "arrow.down.circle", title: "Check for updates",
                  subtitle: "Check enabled sources for new versions of apps and tools.",
                  button: AnyView(LiftButton(title: "Check for updates") { model.checkUpdates() }
                    .accessibilityIdentifier("updates.heroCheck"))) {
            FeatureBullets(bullets: [
                .init(icon: "app.badge", title: "Apps", detail: "Homebrew and App Store."),
                .init(icon: "terminal", title: "Tools", detail: "Homebrew and npm."),
                .init(icon: "checkmark.shield", title: "Review", detail: "Choose which to install."),
            ])
        } links: {
            EmptyView()
        }
    }

    private var checking: some View {
        let finished = model.updateSourcePhases.values.filter { if case .finished = $0 { return true } else { return false } }.count
        let total = model.updateSourcePhases.count
        return HeroStack(section: section, symbol: "magnifyingglass", active: total == 0, progress: total == 0 ? nil : Double(finished) / Double(total),
                         title: "Checking for updates…", subtitle: "Asking Homebrew, npm, and the App Store what’s new.",
                         button: AnyView(BigActionButton(title: "Stop", role: .stop) { model.cancelUpdateCheck() })) {
            EmptyView()
        } links: {
            EmptyView()
        }
    }

    @ViewBuilder private var results: some View {
        let updates = model.eligibleUpdates
        let storeNotices = model.updateReport?.catalogNotices.count ?? 0
        if updates.isEmpty {
            HeroStack(section: section, symbol: "checkmark", title: model.retryableUpdateTargets.isEmpty ? "No updates ready" : "Check incomplete",
                      subtitle: !model.retryableUpdateTargets.isEmpty ? "Some sources didn’t respond. Retry them in Details." : storeNotices > 0 ? "The App Store may have \(storeNotices) more update\(storeNotices == 1 ? "" : "s"); see the details." : recentSummary,
                      button: AnyView(LiftButton(title: "Check for updates") { model.checkUpdates() })) {
                EmptyView()
            } links: {
                SecondaryAction(title: model.expandedDetails.contains(.updates) ? "Hide details" : "Review details", icon: "list.bullet") {
                    model.toggleDetails(.updates)
                }
            }
        } else {
            HeroStack(section: section, symbol: "arrow.down.circle", title: "\(updates.count) update\(updates.count == 1 ? "" : "s") available",
                      subtitle: "Update everything at once. Apps that are open are skipped until you quit them.",
                      button: AnyView(BigActionButton(title: "Update all") {
                          review = UpdateBatch(updates: updates)
                      }.accessibilityIdentifier("updates.updateAll"))) {
                InfoCard(width: 440) {
                    ForEach(Array(updates.prefix(5).enumerated()), id: \.element.id) { index, update in
                        if index > 0 { InfoCardDivider() }
                        HStack(spacing: 12) {
                            Text(update.name).font(.copy).lineLimit(1)
                            Spacer(minLength: 12)
                            Text(update.installed).font(.captionText).monospacedDigit().foregroundStyle(Palette.muted).lineLimit(1)
                            Image(systemName: "arrow.right").font(.captionText).foregroundStyle(Palette.faint)
                            Text(update.available).font(.control).monospacedDigit().foregroundStyle(Palette.blue).lineLimit(1)
                        }
                        .padding(.vertical, 11)
                    }
                    if updates.count > 5 {
                        InfoCardDivider()
                        Text("and \(updates.count - 5) more").font(.captionText).foregroundStyle(Palette.muted).padding(.vertical, 10)
                    }
                }
            } links: {
                SecondaryAction(title: model.expandedDetails.contains(.updates) ? "Hide details" : "Choose updates", icon: "list.bullet") {
                    model.toggleDetails(.updates)
                }
            }
        }
    }

    private var updating: some View {
        let mine = model.updateQueue
        let finished = mine.filter { $0.state.isFinished }.count
        let current = mine.first { $0.state == .updating }
        return HeroStack(section: section, symbol: "arrow.down.circle", active: false,
                         progress: mine.isEmpty ? nil : Double(finished) / Double(mine.count),
                         title: current.map { "Updating \($0.update.name)…" } ?? "Updating…",
                         subtitle: "\(finished) of \(mine.count) done. You can keep using your Mac.") {
            EmptyView()
        } links: {
            SecondaryAction(title: "Show progress", icon: "list.bullet") { model.setDetails(.updates, expanded: true) }
        }
    }

    private var recentSummary: String {
        let updated = model.updateQueue.filter { if case .updated = $0.state { return true } else { return false } }.count
        let problems = model.updateQueue.filter { if case .failed = $0.state { return true } else { return false } }.count
        if updated > 0 || problems > 0 {
            var text = "Updated \(updated) app\(updated == 1 ? "" : "s")."
            if problems > 0 { text += " \(problems) couldn’t update; see the details." }
            return text
        }
        return "Your apps and tools are on their latest versions."
    }
}
