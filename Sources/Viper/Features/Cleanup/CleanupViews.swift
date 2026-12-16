import SwiftUI
import ViperCore

/// Grouped, selectable review of cleanup items. Used by Junk & Leftovers and Storage.
struct CleanupReviewList: View {
    @EnvironmentObject private var model: AppModel
    let target: CleanupTarget
    var search = ""

    var body: some View {
        let state = model.cleanupState(target)
        let removed = Set(state.outcomes.filter { $0.result.succeeded && !$0.restored }.map(\.id))
        let items = (state.report?.items ?? []).filter { !removed.contains($0.id) && (search.isEmpty || $0.url.path.localizedCaseInsensitiveContains(search)) }
        VStack(alignment: .leading, spacing: 18) {
            ForEach(RemovalKind.allCases, id: \.self) { kind in
                let group = items.filter { $0.kind == kind }
                if !group.isEmpty { section(kind, items: group, state: state) }
            }
            if let kept = state.report?.kept, !kept.isEmpty {
                Disclosure("Kept (\(kept.count)) — found, but not offered") {
                    ListCard {
                        ForEach(kept) { item in
                            HStack(spacing: 12) {
                                RowText(title: displayPath(item.url), subtitle: item.reason)
                                Spacer()
                                Button { model.reveal(item.url) } label: { Image(systemName: "arrow.up.right.square") }
                                    .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).help("Reveal in Finder")
                                    .accessibilityLabel("Reveal \(item.url.lastPathComponent) in Finder")
                            }
                            .listRow()
                        }
                    }.padding(.top, 8)
                }.font(.captionText)
            }
        }
    }

    private func section(_ kind: RemovalKind, items: [RemovalItem], state: CleanupState) -> some View {
        let allSelected = items.allSatisfy { state.selection.contains($0.id) }
        return ListSection(kind.rawValue, detail: "\(items.count) · \(bytes(items.reduce(0) { $0 + ($1.size ?? 0) }))") {
            Button(allSelected ? "Deselect all" : "Select all") { model.setCleanupItems(target, items, selected: !allSelected) }
                .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(state.working)
        } content: {
            LazyVStack(spacing: 0) {
                ForEach(items) { item in
                    RemovalRow(item: item, selected: state.selection.contains(item.id)) { model.toggleCleanupItem(target, item) } reveal: { model.reveal(item.url) }
                }
            }
        }
    }
}

/// The primary action for a list of selected items, with its confirmation.
struct CleanupActionBar: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirming = false
    let target: CleanupTarget
    var count: Int
    var size: Int64
    var warned: Int = 0
    var action: () -> Void

    var body: some View {
        let working = model.cleanupState(target).working
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(working ? model.cleanupState(target).progress : (count == 0 ? "Nothing selected" : "\(count) selected · \(bytes(size))"))
                    .font(.switzer(size: 15, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText()).animation(Motion.snappy, value: count)
                Text("Selected items move to the Trash, so you can put them back.")
                    .font(.captionText).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 12)
            if working { ScanPulse() }
            Button { confirming = true } label: { Label("Move to Trash", systemImage: "trash") }
                .buttonStyle(ViperButtonStyle())
                .disabled(count == 0 || working || model.maintenanceBusy || model.installing)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .background(TileSurface(highlighted: count > 0, radius: PageMetrics.cardRadius))
        .confirmationDialog("Move \(count) item\(count == 1 ? "" : "s") to the Trash?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive, action: action)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(bytes(size)) will move to the Trash. You can put everything back until the Trash is emptied." + (warned > 0 ? " \(warned) selected item\(warned == 1 ? " has" : "s have") a warning." : ""))
        }
    }
}

struct CleanupResultCard: View {
    @EnvironmentObject private var model: AppModel
    let target: CleanupTarget

    var body: some View {
        let state = model.cleanupState(target)
        let removed = state.outcomes.filter { $0.result.succeeded && !$0.restored }
        let restored = state.outcomes.filter(\.restored)
        let problems = state.outcomes.filter { !$0.result.succeeded }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                RowGlyph(symbol: problems.isEmpty ? "checkmark" : "exclamationmark", size: 34, tint: problems.isEmpty ? Palette.mint : Palette.yellow)
                VStack(alignment: .leading, spacing: 3) {
                    Text(restored.count > 0 && removed.isEmpty ? "Put back \(restored.count) item\(restored.count == 1 ? "" : "s")"
                         : "Moved \(removed.count) item\(removed.count == 1 ? "" : "s") to the Trash · \(bytes(removed.reduce(0) { $0 + ($1.item.size ?? 0) }))")
                        .font(.switzer(size: 14, weight: .semibold))
                    Text(problems.isEmpty ? "Empty the Trash to free the space." : "\(problems.count) item\(problems.count == 1 ? " was" : "s were") left alone.")
                        .font(.captionText).foregroundStyle(Palette.muted)
                }
                Spacer()
                if state.canPutBack {
                    Button { model.putBackCleanup(target) } label: { Label("Put back", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                        .disabled(model.maintenanceBusy || model.installing)
                }
                Button("Done") { model.dismissCleanupResult(target) }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            ForEach(problems) { outcome in
                HStack(alignment: .top, spacing: 12) {
                    Circle().fill(Palette.yellow).frame(width: 6, height: 6).padding(.top, 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(outcome.item.url.lastPathComponent).font(.switzer(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        if case .skipped(let reason) = outcome.result { Text(reason).font(.captionText).foregroundStyle(Palette.muted) }
                        if case .failed(let reason) = outcome.result { Text(reason).font(.captionText).foregroundStyle(Palette.muted) }
                    }
                    Spacer()
                    Button { model.reveal(outcome.item.url) } label: { Image(systemName: "arrow.up.right.square") }.buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).help("Reveal in Finder")
                }
                .listRow()
            }
        }
        .background(TileSurface(radius: PageMetrics.cardRadius))
        .clipShape(RoundedRectangle(cornerRadius: PageMetrics.cardRadius, style: .continuous))
    }
}

/// Keep status messages readable even without color.
struct NoticeLine: View {
    let text: String
    var color: Color = Palette.yellow
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: color == Palette.yellow ? "exclamationmark.triangle" : color == Palette.mint ? "checkmark.circle" : "info.circle").foregroundStyle(color)
            Text(text).font(.copy).foregroundStyle(Palette.ink.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .noticeBackground(color)
    }
}
