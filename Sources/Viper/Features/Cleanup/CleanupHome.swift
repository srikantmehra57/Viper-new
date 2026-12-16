import SwiftUI
import ViperCore

/// Cleanup's face: scan, see one number, press Clean. The item-by-item review is under Review details.
struct CleanupHome: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let section = Page.leftovers

    private var scanning: Bool { model.junk.loading || model.leftovers.loading }
    private var hasReport: Bool { model.junk.report != nil || model.leftovers.report != nil }
    private var finishedRun: Bool { !model.junk.outcomes.isEmpty || !model.leftovers.outcomes.isEmpty }
    private var foundItems: Int { (model.junk.report?.items.count ?? 0) + (model.leftovers.report?.items.count ?? 0) }

    var body: some View {
        SectionPage(page: .leftovers) {
            Group {
                if model.cleanupWorking { working }
                else if finishedRun { done }
                else if scanning { scanningView }
                else if hasReport { results }
                else { idle }
            }
            .animation(reduceMotion ? nil : Motion.smooth, value: scanning)
        } details: {
            LeftoversView()
        }
    }

    private var idle: some View {
        HeroStack(section: section, title: "Free up disk space",
                  subtitle: "Find temporary files and leftovers from deleted apps.",
                  button: AnyView(LiftButton(title: "Scan for junk") { model.scanAllCleanup() }
                    .accessibilityIdentifier("cleanup.scan"))) {
            FeatureBullets(bullets: [
                .init(icon: "archivebox", title: "Caches", detail: "Data apps can rebuild."),
                .init(icon: "doc.text", title: "Logs and temp files", detail: "Old reports and downloads."),
                .init(icon: "shippingbox", title: "App leftovers", detail: "Files from apps you deleted."),
            ])
        } links: {
            EmptyView()
        }
    }

    private var scanningView: some View {
        HeroStack(section: section, symbol: "magnifyingglass", active: true, title: "Looking for junk…",
                  subtitle: "Checking caches, logs, and leftovers from deleted apps.",
                  button: AnyView(BigActionButton(title: "Stop", role: .stop) {
                      model.cancelCleanupScan(.junk)
                      model.cancelCleanupScan(.leftovers)
                  })) {
            EmptyView()
        } links: {
            EmptyView()
        }
    }

    @ViewBuilder private var results: some View {
        let items = model.recommendedCleanupItems
        if items.isEmpty {
            HeroStack(section: section, symbol: "checkmark",
                      title: foundItems == 0 ? "No cleanup suggested" : "Nothing selected",
                      subtitle: foundItems == 0 ? "Check scan coverage and kept files in Details."
                                                : "We found \(foundItems) item\(foundItems == 1 ? "" : "s"), and you can choose which to clean in Review details.",
                      button: AnyView(LiftButton(title: "Scan for junk") { model.scanAllCleanup() })) {
                EmptyView()
            } links: {
                SecondaryAction(title: "Review details", icon: "list.bullet") { model.toggleDetails(.leftovers) }
            }
        } else {
            HeroStack(section: section, symbol: "bubbles.and.sparkles", title: "Ready to clean",
                      subtitle: "You can restore selected files until you empty the Trash.",
                      button: AnyView(BigActionButton(title: "Move to Trash") {
                          model.withChangeConsent { model.cleanRecommended() }
                      }.accessibilityIdentifier("cleanup.clean"))) {
                VStack(spacing: 20) {
                    BigFigure(value: bytes(model.recommendedCleanupBytes), caption: "of junk found")
                    InfoCard(width: 420) {
                        summaryChip(.junk, title: "System junk", icon: "archivebox")
                        InfoCardDivider()
                        summaryChip(.leftovers, title: "App leftovers", icon: "shippingbox")
                    }
                }
            } links: {
                SecondaryAction(title: model.expandedDetails.contains(.leftovers) ? "Hide details" : "Review details", icon: "list.bullet") {
                    model.toggleDetails(.leftovers)
                }
                SecondaryAction(title: "Scan again", icon: "arrow.clockwise") { model.scanAllCleanup() }
            }
        }
    }

    private var working: some View {
        let progress = model.junk.working ? model.junk.progress : model.leftovers.progress
        return HeroStack(section: section, symbol: "bubbles.and.sparkles", active: true, title: "Cleaning…",
                         subtitle: progress.isEmpty ? "Moving items to the Trash." : progress) {
            EmptyView()
        } links: {
            EmptyView()
        }
    }

    private var done: some View {
        let skipped = model.cleanupSkippedCount
        var subtitle = model.cleanedCount == 0 ? "Nothing needed to move." : "\(bytes(model.cleanedBytes)) moved to the Trash."
        if skipped > 0 { subtitle += " \(skipped) item\(skipped == 1 ? " was" : "s were") in use, so we left \(skipped == 1 ? "it" : "them") alone." }
        return HeroStack(section: section, symbol: "checkmark", title: "Cleanup complete", subtitle: subtitle,
                         button: AnyView(BigActionButton(title: "Done", role: .finish) { model.resetCleanupResults() })) {
            EmptyView()
        } links: {
            if model.canPutBackCleanup {
                SecondaryAction(title: "Put everything back", icon: "arrow.uturn.backward") { model.putBackRecentCleanup() }
            }
            SecondaryAction(title: "Open Trash", icon: "trash") { model.openTrash() }
        }
    }

    private func summaryChip(_ target: CleanupTarget, title: String, icon: String) -> some View {
        let state = model.cleanupState(target)
        let size = state.selectedBytes
        return Button {
            model.requestedCleanupTab = target
            model.setDetails(.leftovers, expanded: true)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 14)).foregroundStyle(Palette.muted).frame(width: 20)
                Text(title).font(.copy).foregroundStyle(Palette.muted)
                Spacer(minLength: 12)
                RowValue(text: state.report == nil ? "Not checked" : bytes(size), muted: state.report == nil)
                RowChevron()
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
