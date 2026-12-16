import SwiftUI
import ViperCore

/// Searchable history of Viper’s own journals. Put back appears only for a recorded Trash copy.
struct ActivitySection: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var filter: ActivityFilter = .all
    @State private var redactPaths = true

    private var events: [ActivityEvent] { model.cachedActivityEvents }

    var body: some View {
        let shown = ActivityTimeline.matching(events, query: search, filter: filter)
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Activity", detail: events.isEmpty ? nil : "\(events.count)") {
                Toggle("Hide paths when copying", isOn: $redactPaths).toggleStyle(.checkbox)
                    .accessibilityIdentifier("activity.redact")
                Button("Copy") { model.copyActivityExport(shown, redactPaths: redactPaths) }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .disabled(shown.isEmpty)
                    .accessibilityIdentifier("activity.copy")
            }
            PageToolbar {
                SearchField(placeholder: "Search activity", text: $search)
                SegmentedTabs(options: ActivityFilter.allCases, title: \.rawValue, selection: $filter)
                    .accessibilityIdentifier("activity.filter")
            }
            if events.isEmpty {
                EmptyPanel(icon: "clock.arrow.circlepath", title: "No activity yet",
                           detail: "Completed installs, updates, cleanups and quits will appear here.")
            } else if shown.isEmpty {
                EmptyPanel(icon: "magnifyingglass", title: "No matching activity", detail: "Try another search or filter.")
            } else {
                ListCard {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(shown.prefix(80)) { event in row(event) }
                        }
                    }
                    .frame(maxHeight: 360)
                }
            }
            Footnote(text: (shown.count > 80 ? "Showing the latest 80 matches. " : "")
                     + "Installs, updates, quits, and permission resets can’t be rolled back. A removed file can be put back only while its recorded Trash copy is still there.")
        }
        .onAppear { model.refreshActivityCache() }
    }

    private func row(_ event: ActivityEvent) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Swatch(color: color(event.tone))
                Text(event.title).font(.rowTitle).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
                Tag(text: event.outcome, color: color(event.tone))
                Text(event.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.captionText).monospacedDigit().foregroundStyle(Palette.faint)
            }
            Text("\(event.kind.rawValue) · \(event.detail)")
                .font(.captionText).foregroundStyle(Palette.muted).lineLimit(2).padding(.leading, 14)
            if !event.log.isEmpty {
                Text(event.log).font(.smallText).foregroundStyle(Palette.faint).lineLimit(3).textSelection(.enabled).padding(.leading, 14)
            }
            if let restore = event.restore {
                Button("Put back") { model.putBackRecordedItem(originalPath: restore.originalPath, trashPath: restore.trashPath, name: event.title, eventID: event.id) }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .disabled(!model.settings.allowReviewedChanges || model.operations.blocker(for: .restore) != nil || model.activityRestoreTask != nil)
                    .accessibilityIdentifier("activity.putBack.\(event.title)")
                    .help(model.settings.allowReviewedChanges ? "Move the recorded Trash copy back to \(restore.originalPath)" : "Enable reviewed changes in Settings before putting a file back.")
                    .padding(.leading, 14)
            }
        }
        .listRow()
        .accessibilityElement(children: .contain)
    }

    private func color(_ tone: ActivityEvent.Tone) -> Color {
        switch tone {
        case .succeeded, .restored: return Palette.mint
        case .failed: return Palette.peach
        case .partial, .interrupted: return Palette.yellow
        }
    }
}
