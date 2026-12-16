import SwiftUI
import ViperCore

/// The quick-tools palette: search the registry, pin favorites, and run the same actions the
/// pages offer. Disabled rows explain why and stay selectable so their pins still work.
struct QuickToolsSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""
    @State private var selectedID: String?
    /// Focus requested by an arrow move; applied once the new row's controls render focusable.
    @State private var pendingFocus: Focus?
    /// Focus carries the tool identity so a reordered or filtered list can't leave the
    /// ring on the wrong row. The Tab chain is search -> run -> pin -> Close -> search.
    private enum Focus: Hashable { case search, run(QuickTool), pin(QuickTool), close }
    @FocusState private var focus: Focus?

    private var tools: [QuickTool] { model.matchingQuickTools(query) }
    /// Falls back to the first result whenever the stored id is filtered out, so keys never see nil.
    private var selected: QuickTool? {
        tools.first(where: { $0.id == selectedID }) ?? tools.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            search
            GlowDivider()
            ScrollViewReader { proxy in
                ZStack {
                    if tools.isEmpty { emptyState } else {
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(tools) { tool in row(tool) }
                            }
                            .padding(2)
                        }
                        .scrollIndicators(.automatic)
                    }
                }
                .frame(maxHeight: .infinity)
                .onChange(of: selected?.id) { _, id in
                    guard let id else { return }
                    if reduceMotion { proxy.scrollTo(id, anchor: .center) }
                    else { withAnimation(Motion.hover) { proxy.scrollTo(id, anchor: .center) } }
                    if let pending = pendingFocus { focus = pending; pendingFocus = nil }
                }
            }
            GlowDivider().padding(.vertical, 2)
            footer
        }
        .padding(18).frame(width: 630, height: 510)
        .background(SheetBackground()).foregroundStyle(Palette.ink).environment(\.colorScheme, .dark)
        .defaultFocus($focus, .search)
        .onAppear { if selected == nil || !tools.contains(where: { $0.id == selectedID }) { selectedID = tools.first?.id } }
        .onChange(of: query) { _, _ in
            // Query edits reconcile selection; pinning reorders but never clears it.
            if !tools.contains(where: { $0.id == selectedID }) { selectedID = tools.first?.id }
            if tools.isEmpty { focus = .search }
        }
        .onKeyPress(.upArrow) { moveSelection(-1); return .handled }
        .onKeyPress(.downArrow) { moveSelection(1); return .handled }
        .onKeyPress(.escape) { close(); return .handled }
        .onKeyPress(keys: ["p", "P"]) { press in
            guard press.modifiers == [.command, .shift], let tool = selected else { return .ignored }
            model.toggleQuickToolPin(tool)
            return .handled
        }
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium)).foregroundStyle(Palette.blue).accessibilityHidden(true)
            TextField("Search quick tools", text: $query, prompt: Text("Search quick tools").foregroundColor(Palette.faint))
                .textFieldStyle(.plain).font(.switzer(size: 19, weight: .medium))
                .focused($focus, equals: .search)
                .onSubmit(activateSelected)
                // The field editor would otherwise swallow these; handled here first.
                .onKeyPress(.upArrow) { moveSelection(-1); return .handled }
                .onKeyPress(.downArrow) { moveSelection(1); return .handled }
                .onKeyPress(.return) { activateSelected(); return .handled }
                .onKeyPress(.escape) { close(); return .handled }
                .accessibilityIdentifier("quickTools.search")
                .accessibilityLabel("Search quick tools")
        }
        .padding(.horizontal, 12).frame(height: 44)
    }

    private func row(_ tool: QuickTool) -> some View {
        let isSelected = tool.id == selected?.id
        let reason = model.quickToolUnavailableReason(tool)
        let pinned = model.pinnedQuickTools.contains(tool)
        let detail = reason ?? model.quickToolDetail(tool)
        let radius: CGFloat = PageMetrics.controlRadius
        return HStack(spacing: 4) {
            Button { model.performQuickTool(tool) } label: {
                HStack(spacing: 12) {
                    RowGlyph(symbol: tool.icon, size: 34, tint: isSelected ? Palette.blue : Palette.muted)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tool.title).font(.rowTitle).foregroundStyle(Palette.ink)
                        Text(detail).font(.captionText).foregroundStyle(reason != nil ? Palette.yellow : Palette.muted).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(reason != nil)
            .focusable(isSelected)
            .focused($focus, equals: .run(tool))
            .onKeyPress(.space) { if isSelected && reason == nil { model.performQuickTool(tool) }; return .handled }
            .keyboardShortcut(isSelected && reason == nil ? .defaultAction : nil)
            .modifier(FocusHalo(kind: .rounded(radius)))
            .help(detail)
            .accessibilityIdentifier("quickTools.row.\(tool.id)")
            .accessibilityLabel("\(tool.title). \(detail)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            if isSelected && reason == nil {
                Image(systemName: "return").font(.captionText).foregroundStyle(Palette.blue)
                    .padding(.trailing, 8).accessibilityHidden(true)
            }
            pinButton(tool, pinned: pinned, focusable: isSelected)
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 7)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Palette.selection)
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Palette.blue.opacity(0.22), lineWidth: 1))
            }
        }
        .id(tool.id)
    }

    /// Pins live outside the execute button so a Space on a focused row can never toggle one by accident.
    private func pinButton(_ tool: QuickTool, pinned: Bool, focusable: Bool) -> some View {
        Button { model.toggleQuickToolPin(tool) } label: {
            Image(systemName: pinned ? "pin.fill" : "pin").font(.system(size: 12, weight: .medium))
        }
        .buttonStyle(ViperButtonStyle(.accent, symbolOnly: true))
        .focusable(focusable)
        .focused($focus, equals: .pin(tool))
        .onKeyPress(.space) { model.toggleQuickToolPin(tool); return .handled }
        .accessibilityIdentifier("quickTools.pin.\(tool.id)")
        .accessibilityLabel(pinned ? "Unpin \(tool.title) from favorites" : "Pin \(tool.title) to favorites")
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 24, weight: .light)).foregroundStyle(Palette.faint)
            Text("No quick tools match “\(query)”.").font(.copy).foregroundStyle(Palette.muted)
            Text("Try fewer words — every term has to match.").font(.smallText).foregroundStyle(Palette.faint)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("quickTools.empty")
    }

    private var footer: some View {
        HStack(spacing: 12) {
            shortcut("↑ ↓", "Choose")
            shortcut("↩", "Run")
            shortcut("⇧ ⌘ P", "Pin")
            Spacer(minLength: 8)
            Button("Close") { close() }
                .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                .keyboardShortcut(.cancelAction)
                .focused($focus, equals: .close)
                .onKeyPress(.space) { close(); return .handled }
                .accessibilityIdentifier("quickTools.close")
        }
    }

    /// The Tab chain is the view order plus `.focusable`: search -> selected enabled run ->
    /// selected pin -> Close -> search, reversed for Shift+Tab. Only the selected row's
    /// controls are focusable and a disabled row's run can't be a key view, so AppKit's
    /// native traversal walks exactly that loop. An `onKeyPress(.tab)` handler cannot be
    /// used on top: returning `.handled` does not stop the window's own key-view move,
    /// so every Tab would step twice.
    /// Arrows move selection and carry run/pin focus to the same role on the new tool
    /// (to its pin when the new row can't run); search and Close keep their roles.
    private func moveSelection(_ step: Int) {
        guard let current = selected, let index = tools.firstIndex(of: current) else { return }
        let next = tools[(index + step + tools.count) % tools.count]
        // The new row's controls aren't `.focusable` until the selection re-render lands, so
        // the carry is a pending request resolved by the onChange above, not a direct write.
        switch focus {
        case .run:
            pendingFocus = model.quickToolUnavailableReason(next) == nil ? .run(next) : .pin(next)
        case .pin:
            pendingFocus = .pin(next)
        default: break
        }
        selectedID = next.id
    }

    private func activateSelected() {
        guard let tool = selected, model.quickToolUnavailableReason(tool) == nil else { return }
        model.performQuickTool(tool)
    }

    private func shortcut(_ keys: String, _ title: String) -> some View {
        HStack(spacing: 6) {
            Text(keys).font(.captionText)
                .padding(.horizontal, 6).frame(height: 22)
                .background(Palette.elevated, in: RoundedRectangle(cornerRadius: 6))
            Text(title).font(.captionText).foregroundStyle(Palette.muted)
        }
    }

    private func close() { model.showingQuickTools = false }
}
