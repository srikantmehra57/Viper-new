import SwiftUI
import ViperCore

/// Exact-duplicate review for the selected folder. Similar photos are intentionally not part of this search.
struct DuplicateSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirming = false

    var body: some View {
        let state = model.duplicateSearch
        VStack(alignment: .leading, spacing: PageMetrics.sectionHeaderSpacing) {
            SectionHeader("Exact duplicates", detail: model.currentDuplicateReport.map { "\($0.groups.count) group\($0.groups.count == 1 ? "" : "s")" }) {
                if model.findingDuplicates {
                    Button("Cancel") { model.cancelDuplicateSearch() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                        .accessibilityIdentifier("duplicates.cancel")
                } else {
                    Button { model.findDuplicates() } label: { Label(model.currentDuplicateReport == nil ? "Find duplicates" : "Search again", systemImage: "square.on.square") }
                        .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                        .disabled(model.scanning || state.working)
                        .accessibilityIdentifier("duplicates.find")
                }
            }
            if model.findingDuplicates {
                DuplicateProgressRow(progress: model.scanProgress)
            }
            if let message = state.message, !model.findingDuplicates {
                NoticeLine(text: message, color: state.report == nil ? Palette.blue : Palette.mint)
            }
            if let report = model.currentDuplicateReport, !model.findingDuplicates {
                summary(report, state: state)
                if !state.outcomes.isEmpty { outcomeLine(state) }
                if report.groups.isEmpty {
                    EmptyPanel(icon: "checkmark", title: "No exact duplicates",
                               detail: report.bounded ? "No exact copies in the files this search was able to hold." : "No exact copies in this folder.")
                } else {
                    ForEach(report.groups) { group in
                        groupCard(group, working: state.working, selection: state.selection)
                    }
                }
                footnote(report)
            } else if !model.findingDuplicates && model.currentDuplicateReport == nil {
                Footnote(text: "Finds files with exactly the same bytes in \(model.selectedFolder.lastPathComponent). One original stays in each group, and nothing is ticked for you. Hard links and cloud-only files are skipped.")
            }
        }
        .confirmationDialog("Move \(state.selection.count) extra cop\(state.selection.count == 1 ? "y" : "ies") to the Trash?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) { model.cleanDuplicateSelection() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(bytes(state.selectedBytes)) will move to the Trash. The original in each group stays where it is. You can put copies back until the Trash is emptied.")
        }
    }

    private func summary(_ report: DuplicateReport, state: DuplicateSearchState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(bytes(report.reclaimableBytes)).font(.switzer(size: 22, weight: .medium)).tracking(-0.5).monospacedDigit()
                            .accessibilityIdentifier("duplicates.reclaimable")
                        Text("in extra copies").font(.captionText).foregroundStyle(Palette.muted)
                    }
                    Text(state.working ? state.progressText
                         : (state.selection.isEmpty ? "\(report.filesHashed.formatted()) files compared · \(report.filesSeen.formatted()) seen"
                            : "\(state.selection.count) selected · \(bytes(state.selectedBytes))"))
                        .font(.captionText).monospacedDigit().foregroundStyle(Palette.muted)
                }
                Spacer()
                if !report.groups.isEmpty {
                    Button { confirming = true } label: { Label("Move copies to Trash", systemImage: "trash") }
                        .buttonStyle(ViperButtonStyle())
                        .disabled(state.selection.isEmpty || state.working || model.maintenanceBusy || model.installing)
                        .accessibilityIdentifier("duplicates.trash")
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .background(TileSurface(highlighted: !state.selection.isEmpty, radius: PageMetrics.cardRadius))
            if report.bounded {
                NoticeLine(text: "This search stopped remembering new file sizes so it wouldn’t hold an unbounded list. Search a smaller folder for a complete result.")
                    .accessibilityIdentifier("duplicates.bounded")
            }
            if report.hasLimitedCoverage {
                NoticeLine(text: "Coverage is partial (\(report.unreadableCount) unreadable, \(report.skippedCloudItems) cloud-only, \(report.omittedVolumes) on other volumes). Copies in skipped locations weren’t compared.")
                    .accessibilityIdentifier("duplicates.partialCoverage")
            }
        }
    }

    private func footnote(_ report: DuplicateReport) -> some View {
        Footnote(text: "Skipped \(report.skippedHardLinks) hard links, \(report.skippedCloudItems) cloud-only items, \(report.skippedLinks) symbolic links, and \(report.omittedVolumes) entries on other volumes; \(report.unreadableCount) items couldn’t be read. The estimate is the allocated size of the extra copies, and shared APFS clones may free less.")
    }

    private func outcomeLine(_ state: DuplicateSearchState) -> some View {
        let moved = state.outcomes.filter { $0.result.succeeded }
        let left = state.outcomes.filter { !$0.result.succeeded }
        return NoticeLine(text: "Moved \(moved.count) cop\(moved.count == 1 ? "y" : "ies") to the Trash." + (left.isEmpty ? " Empty the Trash to free the space." : " \(left.count) left alone."),
                          color: left.isEmpty ? Palette.mint : Palette.yellow)
    }

    private func groupCard(_ group: DuplicateGroup, working: Bool, selection: Set<String>) -> some View {
        ListCard {
            HStack {
                Text("\(group.files.count) copies").font(.switzer(size: 12.5, weight: .semibold))
                Text(group.digest.prefix(12)).font(.switzer(size: 10.5)).monospacedDigit().foregroundStyle(Palette.faint)
                Spacer()
                Text("\(bytes(group.reclaimableBytes)) extra").font(.captionText).monospacedDigit().foregroundStyle(Palette.muted)
            }
            .listRow()
            .background(Palette.well.opacity(0.65))
            ForEach(group.files) { file in
                fileRow(file, working: working, selected: selection.contains(file.id))
            }
        }
    }

    private func fileRow(_ file: DuplicateFile, working: Bool, selected: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if file.retained || file.kept {
                Image(systemName: file.retained ? "checkmark" : "pin")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .frame(width: 16, height: 16)
                    .accessibilityLabel(file.retained ? "Retained original" : "Kept file")
            } else {
                Toggle(isOn: Binding(get: { selected }, set: { _ in model.toggleDuplicate(file) })) { EmptyView() }
                    .toggleStyle(.checkbox)
                    .disabled(working)
                    .accessibilityLabel("Select extra copy \(file.url.lastPathComponent)")
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(file.url.lastPathComponent).font(.rowTitle).lineLimit(1).truncationMode(.middle)
                    if file.retained { Tag(text: "Original", color: Palette.mint) }
                    if file.kept { Tag(text: "Kept") }
                }
                Text(displayPath(file.url.deletingLastPathComponent()) + " · " + (file.modified.map { "Modified \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "Modified unknown"))
                    .font(.captionText).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                    .help(file.url.path)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button { model.quickLook(file.url) } label: { Image(systemName: "eye") }
                    .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).help("Quick Look").accessibilityLabel("Quick Look \(file.url.lastPathComponent)")
                Button { model.reveal(file.url) } label: { Image(systemName: "arrow.up.right.square") }
                    .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).help("Reveal in Finder").accessibilityLabel("Reveal \(file.url.lastPathComponent) in Finder")
            }
            RowValue(text: bytes(file.allocatedBytes), muted: !selected).frame(minWidth: 60, alignment: .trailing)
        }
        .listRow(selected: selected, inset: 44)
    }
}

private struct DuplicateProgressRow: View {
    @ObservedObject var progress: ScanProgressModel

    var body: some View {
        HStack(spacing: 12) {
            ScanPulse()
            VStack(alignment: .leading, spacing: 3) {
                Text(progress.duplicates?.phase == .hashing ? "Checking bytes…" : "Grouping files of the same size…")
                    .font(.rowTitle)
                Text(progressDetail(progress.duplicates))
                    .font(.captionText).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
            }
        }
        .padding(.horizontal, 4).padding(.vertical, 6)
    }

    private func progressDetail(_ progress: DuplicateProgress?) -> String {
        guard let progress else { return "Starting the search. You can cancel at any time." }
        let name = URL(fileURLWithPath: progress.currentPath).lastPathComponent
        switch progress.phase {
        case .grouping: return "\(progress.filesSeen.formatted()) files seen · \(name)"
        case .hashing: return "\(progress.hashed.formatted()) of \(progress.candidates.formatted()) checked · \(name)"
        }
    }
}
