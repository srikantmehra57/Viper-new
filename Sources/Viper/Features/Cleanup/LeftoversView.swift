import SwiftUI
import ViperCore

struct LeftoversView: View {
    @EnvironmentObject private var model: AppModel
    @State private var tab: CleanupTarget = .junk
    @State private var search = ""

    var body: some View {
        let state = model.cleanupState(tab)
        PageHeading("Cleanup review", subtitle: tab == .junk ? "Caches, logs, old temporary files, and build data." : "Files left behind by apps that are no longer installed.") {
            if state.loading {
                Button("Cancel scan") { model.cancelCleanupScan(tab) }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
            } else {
                Button { model.scanCleanup(tab) } label: { Label(state.report == nil ? "Scan" : "Scan again", systemImage: "arrow.clockwise") }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(state.working)
            }
        }
        PageToolbar {
            SegmentedTabs(options: [CleanupTarget.junk, .leftovers], title: \.rawValue, selection: Binding(get: { tab }, set: { tab = $0; search = "" }))
                .onAppear(perform: applyRequestedCleanupTab)
                .onChange(of: model.requestedCleanupTab) { _, _ in applyRequestedCleanupTab() }
            Spacer(minLength: 12)
            if let report = state.report, !report.items.isEmpty {
                SearchField(placeholder: "Search results", text: $search).frame(maxWidth: 260)
            }
        }
        if state.loading {
            HStack(spacing: 10) {
                ScanPulse()
                Text(tab == .junk ? "Measuring caches, logs, and temporary files…" : "Checking which app owns each file…")
                    .font(.copy).foregroundStyle(Palette.muted)
            }
            .padding(.vertical, 6)
        }
        if !state.outcomes.isEmpty { CleanupResultCard(target: tab) }
        if let report = state.report {
            if report.items.isEmpty {
                EmptyPanel(icon: report.inventoryIncomplete || !report.unavailable.isEmpty ? "exclamationmark.triangle" : "checkmark",
                           title: report.inventoryIncomplete || !report.unavailable.isEmpty ? "The scan had limited access" : "Nothing to clean",
                           detail: "Check the scan coverage and any kept items below.")
                    .accessibilityIdentifier("cleanup.empty")
            } else {
                CleanupActionBar(target: tab, count: state.selection.count, size: state.selectedBytes, warned: state.selectedItems.filter { $0.warning != nil }.count) {
                    model.withChangeConsent { model.cleanSelected(tab) }
                }
            }
            if report.inventoryIncomplete {
                NoticeLine(text: "App ownership couldn’t be fully checked, so possible leftovers were kept. Restore access to the application folders and scan again.")
                    .accessibilityIdentifier("cleanup.inventoryIncomplete")
            }
            if !report.unavailable.isEmpty {
                NoticeLine(text: "\(report.unavailable.count) location\(report.unavailable.count == 1 ? "" : "s") couldn’t be read. See Scan coverage below.")
                    .accessibilityIdentifier("cleanup.unavailable")
            }
            CleanupReviewList(target: tab, search: search)
            VStack(alignment: .leading, spacing: 10) {
                Disclosure("Scan coverage") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(report.locations, id: \.self) { Text(displayPath(URL(fileURLWithPath: $0))) }
                        if !report.unavailable.isEmpty { Text("Couldn’t read: \(report.unavailable.joined(separator: ", "))") }
                        Text(tab == .junk ? "macOS system caches, iCloud data, and Viper’s own cache are skipped. Folders are measured, never opened."
                             : "Only third-party reverse-DNS identifiers are considered. Apple items, symbolic links, and anything matching an installed or running app are excluded.")
                    }.font(.captionText).foregroundStyle(Palette.muted).padding(.top, 6)
                }.font(.captionText).accessibilityIdentifier("cleanup.coverage")
                Footnote(text: (model.settings.preselectRebuildableItems
                         ? "Confident, rebuildable items are ticked for you. Settings and app data always need your own choice."
                         : "Nothing is ticked for you. Choose what to clean; nothing moves until you confirm.")
                         + " Scanned \(report.completedAt.formatted(date: .omitted, time: .shortened)).")
                    .accessibilityIdentifier("cleanup.selectionHelp")
            }
        } else if !state.loading {
            EmptyPanel(icon: "sparkles", title: "Ready when you are", detail: state.message ?? "Scan to see what can be cleaned. Nothing moves until you confirm.")
        }
    }

    private func applyRequestedCleanupTab() {
        guard let requested = model.requestedCleanupTab else { return }
        tab = requested
        search = ""
        model.requestedCleanupTab = nil
    }
}
