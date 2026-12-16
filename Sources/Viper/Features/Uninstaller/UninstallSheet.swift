import AppKit
import SwiftUI
import ViperCore

struct UninstallSheet: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirming = false
    @State private var enablingChanges = false
    let session: UninstallSession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 28).padding(.top, 28).padding(.bottom, 20)
            Rectangle().fill(Palette.line).frame(height: 1)
            Group {
                switch session.phase {
                case .scanning: scanning
                case .review: review
                case .removing: removing
                case .finished: finished
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Rectangle().fill(Palette.line).frame(height: 1)
            footer.padding(.horizontal, 28).padding(.vertical, 16)
        }
        .frame(minWidth: 680, idealWidth: 780, maxWidth: 860, minHeight: 520, idealHeight: 680, maxHeight: 760)
        .background(SheetBackground()).foregroundStyle(Palette.ink)
        .environment(\.colorScheme, .dark)
        .animation(Motion.smooth, value: session.phase)
        .interactiveDismissDisabled(session.phase == .removing)
        .confirmationDialog(confirmTitle, isPresented: $confirming, titleVisibility: .visible) {
            Button("Uninstall \(session.target.name)", role: .destructive) { model.confirmUninstall() }
            Button("Keep \(session.target.name)", role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
        .confirmationDialog("Enable reviewed changes?", isPresented: $enablingChanges, titleVisibility: .visible) {
            Button("Enable reviewed changes") { model.settings.allowReviewedChanges = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This enables actions you review in Viper. Nothing is removed now. Review the selected files, then choose Uninstall and confirm separately.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            switch session.target {
            case .app(let app): AppIconView(path: app.url.path, size: 60)
            case .tool: ToolIcon(size: 52)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(session.target.name).font(.sheetTitle).tracking(-0.5).lineLimit(1)
                Text(subtitle).font(.captionText).foregroundStyle(Palette.muted).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer()
            Tag(text: phaseLabel, color: session.phase == .finished ? Palette.mint : Palette.ink, pulse: session.phase == .scanning || session.phase == .removing)
                .id(phaseLabel).transition(.opacity)
        }
    }

    private var subtitle: String {
        switch session.target {
        case .app(let app): return ["Version \(app.version)", app.bundleIdentifier, app.url.path].compactMap { $0 }.joined(separator: " · ")
        case .tool(let tool): return ["Version \(tool.version)", tool.sourceLabel, tool.commands.isEmpty ? nil : "Commands: " + tool.commands.prefix(6).joined(separator: ", ")].compactMap { $0 }.joined(separator: " · ")
        }
    }

    private var phaseLabel: String {
        switch session.phase {
        case .scanning: return "Looking"
        case .review: return "Review"
        case .removing: return "Removing"
        case .finished: return "Done"
        }
    }

    // MARK: Phases

    private var scanning: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) { ScanPulse(); Text(session.progress).font(.copy) }
            Footnote(text: "Viper reads file names and sizes in your Library and home folder. Nothing is changed yet.")
        }.padding(28)
    }

    private var review: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let failure = session.failure { banner(failure, icon: "exclamationmark.triangle", color: Palette.peach) }
                if let plan = session.plan {
                    ForEach(plan.blockers, id: \.self) { banner($0, icon: "hand.raised", color: Palette.peach) }
                    ForEach(plan.notes, id: \.self) { banner($0, icon: "exclamationmark.triangle", color: Palette.yellow) }
                    if let reason = model.uninstallBlockReason, !model.isRunning(session.target) {
                        banner(reason, icon: "lock", color: Palette.yellow)
                            .accessibilityIdentifier("uninstall.blockReason")
                        if !model.settings.preservedJournals.isEmpty {
                            Button("Review recovery journal in Settings") { model.closeUninstall(); model.page = .settings }
                                .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                        }
                    }
                    if model.isRunning(session.target) {
                        HStack(spacing: 12) {
                            Circle().fill(Palette.yellow).frame(width: 6, height: 6)
                            Text("\(session.target.name) is open. Quit it first so it can save its work.")
                                .font(.copy).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Quit \(session.target.name)") { model.quitUninstallTarget() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .noticeBackground(Palette.yellow)
                    }
                    if plan.canProceed {
                        summary(plan)
                        ForEach(RemovalKind.allCases, id: \.self) { kind in
                            let items = plan.items.filter { $0.kind == kind }
                            if !items.isEmpty { section(kind, items: items) }
                        }
                    }
                    if !plan.kept.isEmpty {
                        Disclosure("Kept (\(plan.kept.count)) — found, but not removed") {
                            ListCard {
                                ForEach(plan.kept) { item in
                                    HStack(spacing: 12) {
                                        RowText(title: displayPath(item.url), subtitle: item.reason)
                                        Spacer()
                                        revealButton(item.url)
                                    }
                                    .listRow()
                                }
                            }.padding(.top, 8)
                        }.font(.captionText)
                    }
                    Disclosure("What Viper checks") {
                        Text("Your Library’s Preferences, Application Support, Containers, Group Containers, Application Scripts, Caches, HTTP storage, WebKit, Cookies, Logs, Saved Application State, and LaunchAgents, plus hidden folders in your home named after the app or command. The app or package itself is required. Only clearly matched caches and logs are preselected when automatic selection is enabled in Settings. Settings, app data, and likely matches need your selection. System-wide items under /Library are kept. Files in Documents, Desktop, and projects are never included.")
                            .font(.captionText).foregroundStyle(Palette.muted).padding(.top, 6).fixedSize(horizontal: false, vertical: true)
                    }.font(.captionText)
                }
            }.padding(28)
        }
    }

    private func summary(_ plan: UninstallPlan) -> some View {
        let likely = plan.items.filter { $0.confidence == .likely }
        return VStack(alignment: .leading, spacing: 6) {
            (Text(bytes(session.selectedBytes)).foregroundStyle(Palette.ink)
             + Text("  ·  \(session.selectedItems.count) of \(plan.items.count) items").foregroundStyle(Palette.faint))
                .font(.switzer(size: 26, weight: .medium)).tracking(-0.6).monospacedDigit()
                .contentTransition(.numericText())
            Text((likely.isEmpty ? "Everything listed was matched by \(session.target.name)’s identifier."
                 : "\(likely.count) likely match\(likely.count == 1 ? " needs" : "es need") your review before including.")
                 + " Choose the related settings, data, and caches to remove too.")
                .font(.copy).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func section(_ kind: RemovalKind, items: [RemovalItem]) -> some View {
        let optional = items.filter { !$0.isRequired }
        let allSelected = optional.allSatisfy { session.selection.contains($0.id) }
        return ListSection(kind.rawValue, detail: "\(items.count) · \(bytes(items.reduce(0) { $0 + ($1.size ?? 0) }))") {
            if optional.count > 1 {
                Button(allSelected ? "Deselect all" : "Select all") { model.setUninstallItems(optional, selected: !allSelected) }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
            }
        } content: {
            ForEach(items) { item in
                RemovalRow(item: item, selected: session.selection.contains(item.id)) { model.toggleUninstallItem(item) } reveal: { model.reveal(item.url) }
            }
        }
    }

    private var removing: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) { ScanPulse(); Text(session.progress).font(.rowTitle) }
            Footnote(text: "Each item is checked again just before it moves, and anything that changed since the review is left alone.")
        }.padding(28)
    }

    private var finished: some View {
        let removed = session.outcomes.filter { $0.result.succeeded && !$0.restored }
        let restored = session.outcomes.filter(\.restored)
        let problems = session.outcomes.filter { !$0.result.succeeded }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let failure = session.failure { banner(failure, icon: "exclamationmark.triangle", color: Palette.peach) }
                VStack(alignment: .leading, spacing: 6) {
                    Text(headline(removed: removed.count, problems: problems.count, restored: restored.count)).font(.switzer(size: 24, weight: .semibold)).tracking(-0.5)
                    Text(resultSummary)
                        .font(.copy).foregroundStyle(Palette.muted)
                }
                ListCard {
                    ForEach(session.outcomes) { outcome in
                        HStack(alignment: .center, spacing: 12) {
                            RowGlyph(symbol: icon(outcome), size: 26,
                                     tint: outcome.result.succeeded ? Palette.mint : Palette.yellow)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(outcome.item.url.lastPathComponent).font(.rowTitle).lineLimit(1).truncationMode(.middle)
                                Text(detail(outcome)).font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            if !outcome.result.succeeded || outcome.restored { revealButton(outcome.item.url) }
                        }
                        .listRow(inset: 54)
                    }
                }
            }.padding(28)
        }
    }

    private func headline(removed: Int, problems: Int, restored: Int) -> String {
        if restored > 0 && removed == 0 { return "Put back \(restored) item\(restored == 1 ? "" : "s")" }
        if removed == 0 { return "Nothing was removed" }
        if problems == 0 { return "\(session.target.name) is uninstalled" }
        return "Removed \(removed) item\(removed == 1 ? "" : "s"). \(problems) need\(problems == 1 ? "s" : "") attention."
    }

    private var resultSummary: String {
        let trashed = session.outcomes.filter { outcome in
            guard !outcome.restored, case .removed(let location?) = outcome.result else { return false }
            return !location.path.isEmpty
        }
        if !trashed.isEmpty {
            return "\(bytes(trashed.reduce(0) { $0 + ($1.item.size ?? 0) })) moved to the Trash. Emptying the Trash frees that space."
        }
        if session.outcomes.contains(where: { $0.result.succeeded && !$0.restored }) {
            return "Removed by the package manager. Reinstall the package if you need it again."
        }
        return "Review each result below."
    }

    private func icon(_ outcome: RemovalOutcome) -> String {
        if outcome.restored { return "arrow.uturn.backward" }
        switch outcome.result {
        case .removed: return "checkmark"
        case .skipped: return "minus.circle"
        case .failed: return "exclamationmark.triangle"
        }
    }

    private func detail(_ outcome: RemovalOutcome) -> String {
        if outcome.restored { return "Put back at \(displayPath(outcome.item.url))." }
        switch outcome.result {
        case .removed(let trash): return trash == nil ? "Removed by the package manager." : "Moved to the Trash from \(displayPath(outcome.item.url))."
        case .skipped(let reason), .failed(let reason): return reason
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            switch session.phase {
            case .scanning:
                Spacer()
                Button("Cancel") { model.closeUninstall() }.buttonStyle(ViperButtonStyle(.secondary)).keyboardShortcut(.cancelAction)
            case .review:
                Text(isPackage ? "Package removal needs a reinstall to undo." : "Files go to the Trash, so you can put them back.")
                    .font(.captionText).foregroundStyle(Palette.muted)
                Spacer()
                Button("Cancel") { model.closeUninstall() }.buttonStyle(ViperButtonStyle(.secondary)).keyboardShortcut(.cancelAction)
                if session.plan == nil {
                    Button("Try again") { model.retryUninstallReview() }.buttonStyle(ViperButtonStyle(.primary))
                } else if session.plan?.canProceed == true, !model.settings.allowReviewedChanges {
                    Button("Enable reviewed changes…") { enablingChanges = true }
                        .buttonStyle(ViperButtonStyle(.primary))
                        .accessibilityIdentifier("uninstall.enableChanges")
                } else {
                    Button("Uninstall") { confirming = true }
                        .buttonStyle(ViperButtonStyle(.primary))
                        .disabled(!(session.plan?.canProceed ?? false) || model.uninstallBlockReason != nil)
                        .accessibilityLabel("Review uninstall of \(session.target.name)")
                        .accessibilityIdentifier("uninstall.reviewConfirm")
                }
            case .removing:
                Text("Please wait. Viper finishes this before it quits.").font(.captionText).foregroundStyle(Palette.muted)
                Spacer()
            case .finished:
                if session.restoring {
                    HStack(spacing: 8) { ScanPulse(); Text("Putting items back…").font(.captionText).foregroundStyle(Palette.muted) }
                } else if session.canPutBack {
                    Button { model.putBackUninstalled() } label: { Label("Put everything back", systemImage: "arrow.uturn.backward") }
                        .buttonStyle(ViperButtonStyle(.secondary))
                        .disabled(model.maintenanceBusy || model.installing)
                }
                if session.outcomes.first?.result.succeeded == false {
                    Button("Review again") { model.retryUninstallReview() }.buttonStyle(ViperButtonStyle(.secondary))
                        .disabled(session.restoring)
                }
                Spacer()
                Button("Done") { model.closeUninstall() }.buttonStyle(ViperButtonStyle(.primary)).keyboardShortcut(.defaultAction)
                    .disabled(session.restoring)
            }
        }
    }

    private var isPackage: Bool { if case .packageUninstall = session.plan?.required?.action { return true } else { return false } }
    private var trashCount: Int { session.selectedItems.filter { $0.action == .trash }.count }

    private var confirmTitle: String { "Uninstall \(session.target.name)?" }

    private var confirmMessage: String {
        var lines: [String] = []
        let trashBytes = session.selectedItems.filter { $0.action == .trash }.reduce(0) { $0 + ($1.size ?? 0) }
        if trashCount > 0 { lines.append("\(trashCount) item\(trashCount == 1 ? "" : "s") (\(bytes(trashBytes))) will move to the Trash. Settings and data in them are gone for good once you empty the Trash.") }
        if isPackage, case .packageUninstall(let request)? = session.plan?.required?.action {
            lines.append("\(request.runtime.manager.rawValue) will run “\(request.displayCommand)”. That part can’t be put back from the Trash; reinstall it instead.")
        }
        let warned = session.selectedItems.filter { $0.warning != nil }.count
        if warned > 0 { lines.append("\(warned) selected item\(warned == 1 ? " has" : "s have") a warning. Review them before continuing.") }
        return lines.joined(separator: "\n\n")
    }

    // MARK: Helpers

    private func banner(_ text: String, icon: String, color: Color) -> some View {
        NoticeLine(text: text, color: color)
    }

    private func revealButton(_ url: URL) -> some View {
        RevealFileButton(url: url) { model.reveal(url) }
    }
}

private struct RevealFileButton: View {
    let url: URL
    let reveal: () -> Void
    @State private var exists = false

    var body: some View {
        Button(action: reveal) { Image(systemName: "arrow.up.right.square") }
            .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true))
            .help("Reveal in Finder")
            .accessibilityLabel("Reveal \(url.lastPathComponent) in Finder")
            .disabled(!exists)
            .task(id: url) {
                let path = url.path
                let found = await Task.detached(priority: .utility) {
                    FileManager.default.fileExists(atPath: path)
                }.value
                if !Task.isCancelled { exists = found }
            }
    }
}

struct RemovalRow: View {
    let item: RemovalItem
    let selected: Bool
    let toggle: () -> Void
    let reveal: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Toggle(isOn: Binding(get: { selected }, set: { _ in toggle() })) { EmptyView() }
                .toggleStyle(.checkbox).disabled(item.isRequired)
                .accessibilityLabel("Include \(item.url.lastPathComponent)")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.url.lastPathComponent).font(.rowTitle).lineLimit(1).truncationMode(.middle)
                    if item.isRequired { Tag(text: "Required") }
                    else if item.confidence != .exact { Tag(text: "Likely match", color: Palette.yellow) }
                }
                Text(item.reason).font(.captionText).foregroundStyle(Palette.muted).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(displayPath(item.url)).font(.smallText).foregroundStyle(Palette.faint)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                if let warning = item.warning {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle().fill(Palette.yellow).frame(width: 5, height: 5)
                        Text(warning).font(.captionText).foregroundStyle(Palette.yellow).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 8)
            RowValue(text: item.size.map(bytes) ?? "—", muted: !selected)
            Button(action: reveal) { Image(systemName: "arrow.up.right.square") }
                .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).help("Reveal in Finder").accessibilityLabel("Reveal \(item.url.lastPathComponent) in Finder")
                .opacity(hovering ? 1 : 0.8)
        }
        .listRow(hovering: hovering, selected: selected, inset: 48)
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture { toggle() }
    }
}

func displayPath(_ url: URL) -> String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
}
