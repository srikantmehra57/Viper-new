import AppKit
import SwiftUI
import ViperCore

struct UpdateBatch: Identifiable {
    let id = UUID()
    let updates: [AvailableUpdate]
}

struct UpdatesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var pending: [AvailableUpdate] = []
    /// The batch under review. The sheet is presented from this value, so it can never open before its updates are set.
    @State private var review: UpdateBatch?
    @State private var enablingChanges = false
    @State private var expanded: String?
    /// Update ids the user checked; intersected with the still-eligible ids before use.
    private var selected: Set<String> {
        get { model.updateSelection ?? [] }
        nonmutating set { model.updateSelection = newValue }
    }

    private var updates: [AvailableUpdate] { (model.updateReport?.updates ?? []).filter { model.updateSourceEnabled($0.source) && !model.isIgnored($0) } }
    private var ignored: [AvailableUpdate] { (model.updateReport?.updates ?? []).filter { model.isIgnored($0) } }
    private var direct: [AvailableUpdate] {
        updates.filter { PackageUpgrade($0) != nil && !isDone($0) }
    }
    private var busy: Bool { model.installing || model.detectingInstalls || model.refreshingCatalog || model.reviewTask != nil || model.uninstalling || model.cleaning || model.freeingMemory || model.resettingPermissions || model.verifyingRecovery }
    private var searchQuery: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func matchesSearch(_ update: AvailableUpdate) -> Bool {
        searchQuery.isEmpty
            || update.name.localizedCaseInsensitiveContains(searchQuery)
            || update.package.localizedCaseInsensitiveContains(searchQuery)
    }
    /// Updates still waiting. Finished ones move to Last updated.
    private var available: [AvailableUpdate] { updates.filter { !isDone($0) } }
    private var visibleAvailable: [AvailableUpdate] { available.filter(matchesSearch) }
    private var visibleDirect: [AvailableUpdate] { direct.filter(matchesSearch) }
    private var visibleEligible: [AvailableUpdate] { eligible.filter(matchesSearch) }
    private var lastUpdated: [InstallJournalEntry] { InstallJournal.lastUpdated(model.installJournal) }
    private var eligible: [AvailableUpdate] { updates.filter(isEligible) }
    private var chosen: [AvailableUpdate] { eligible.filter { selected.contains($0.ignoreKey) } }

    private func isEligible(_ update: AvailableUpdate) -> Bool {
        guard model.updateSourceEnabled(update.source), PackageUpgrade(update) != nil, !model.isIgnored(update), !isDone(update) else { return false }
        let state = model.updateState(for: update)
        return state != .queued && state != .updating
    }

    private var headingSubtitle: String {
        if model.checkingUpdates {
            let active = UpdateSource.allCases.filter { model.updateSourcePhases[$0] != nil && model.updateSourcePhases[$0] != .finished }
            var text = active.isEmpty ? "Finishing up…" : "Checking \(active.map(\.rawValue).joined(separator: ", "))…"
            if !updates.isEmpty { text += " · \(updates.count) update\(updates.count == 1 ? "" : "s") found so far" }
            return text
        }
        if let report = model.updateReport { return summary + " · Last checked \(report.checkedAt.formatted(date: .abbreviated, time: .shortened))" }
        return "Check for updates when you’re ready. Nothing updates automatically."
    }

    private var failedCount: Int { model.retryableUpdateTargets.count }

    var body: some View {
        PageHeading("Update review", subtitle: headingSubtitle) {
            if model.checkingUpdates {
                ScanPulse()
                Button("Cancel check") { model.cancelUpdateCheck() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .accessibilityIdentifier("updates.cancelCheck")
            } else {
                if failedCount > 0 {
                    Button { model.retryFailedUpdateChecks() } label: { Label("Retry failed sources (\(failedCount))", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(busy || model.updating)
                        .accessibilityIdentifier("updates.retry")
                }
                Button { model.checkUpdates() } label: { Label(model.updateReport == nil ? "Check for updates" : "Check again", systemImage: "arrow.clockwise") }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(busy || model.updating)
                    .accessibilityIdentifier("updates.check")
            }
        }
            // Dialogs must hang off a view that is actually on screen; EmptyView never presents them.
            .sheet(item: $review, onDismiss: { pending = [] }) { batch in
                UpdateReviewSheet(pending: batch.updates) {
                    withAnimation(Motion.smooth) { _ = model.applyUpdates(batch.updates) }
                    model.updateSelection = nil
                }.environmentObject(model)
            }
            .confirmationDialog("Updates are off in read-only mode", isPresented: $enablingChanges, titleVisibility: .visible) {
                Button("Turn on reviewed changes") {
                    model.settings.allowReviewedChanges = true
                    // Let the first dialog close before asking to confirm the update itself.
                    let updates = pending
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { review = UpdateBatch(updates: updates) }
                }
                Button("Cancel", role: .cancel) { pending = [] }
            } message: {
                Text("Viper is in read-only safety mode, so it can check for updates but not install them. Turning on reviewed changes lets Viper run the package manager for updates you confirm. You can switch back in Settings.")
            }
        if model.updating {
            let active = model.updateQueue.filter { $0.state != .cancelled }
            let waiting = active.filter { $0.state == .queued }.count
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    ScanPulse()
                    Text(progressTitle).font(.switzer(size: 15, weight: .semibold)).contentTransition(.numericText())
                    Spacer()
                    if waiting > 0 {
                        Button("Cancel waiting") { model.cancelPendingUpdates() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    }
                }
                QueueSummaryBar(finished: active.filter { $0.state.isFinished }.count, total: active.count,
                                current: active.first { $0.state == .updating }?.progress, title: "Overall progress")
                Text("Updates run one at a time. The active one finishes even if you quit; waiting ones can be cancelled.")
                    .font(.captionText).foregroundStyle(Palette.muted)
            }
            .padding(20)
            .background(TileSurface(highlighted: true, radius: PageMetrics.cardRadius))
        }
        if let message = model.updateMessage { NoticeLine(text: message, color: Palette.blue) }
        InterruptedOperationsCard(kind: .update)
        if model.checkingUpdates {
            ListSection("Checking sources") {
                ForEach(UpdateSource.allCases.filter { model.updateSourcePhases[$0] != nil }, id: \.self) { source in
                    phaseRow(source).listRow(inset: 50)
                }
            }
        }
        VStack(alignment: .leading, spacing: PageMetrics.sectionHeaderSpacing) {
            SectionHeader("Available", detail: available.isEmpty ? nil : "\(available.count)") {
                let toggleTarget = searchQuery.isEmpty ? eligible : visibleEligible
                if !toggleTarget.isEmpty {
                    let allSelected = toggleTarget.allSatisfy { selected.contains($0.ignoreKey) }
                    Button(allSelected ? (searchQuery.isEmpty ? "Deselect all" : "Deselect shown")
                                       : (searchQuery.isEmpty ? "Select all" : "Select shown")) {
                        let ids = Set(toggleTarget.map(\.ignoreKey))
                        if allSelected { selected.subtract(ids) } else { selected.formUnion(ids) }
                    }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(model.checkingUpdates || model.updating || busy)
                    .help(searchQuery.isEmpty ? "Selects every eligible update." : "Selects only the eligible updates shown by your search.")
                }
            }
            if !available.isEmpty {
                PageToolbar {
                    SearchField(placeholder: "Search updates", text: $search).frame(maxWidth: 280)
                    Spacer(minLength: 8)
                    updateButtons
                }
                if visibleAvailable.isEmpty {
                    EmptyPanel(icon: "magnifyingglass", title: "No matching updates", detail: "Try another search term or clear your search.")
                } else {
                    ListCard {
                        ForEach(visibleAvailable) { update in row(update) }
                    }
                }
            } else if model.checkingUpdates {
                EmptyPanel(icon: "magnifyingglass", title: "Looking for updates…", detail: "Updates appear here as each source finishes. The App Store is paced to a few seconds per app.")
            } else if model.updateReport == nil, let saved = model.updateSummary {
                EmptyPanel(icon: "clock", title: "\(saved.confirmedUpdates) updates at the last check",
                           detail: "Saved from \(saved.checkedAt.formatted(date: .abbreviated, time: .shortened)). Check again to confirm what’s available before choosing updates.")
                    .accessibilityIdentifier("updates.savedSummary")
                if saved.failedChecks > 0 {
                    NoticeLine(text: "\(saved.failedChecks) source checks failed last time, so their update status is unknown.")
                }
                if saved.catalogNotices > 0 {
                    Footnote(text: "\(saved.catalogNotices) unverified App Store catalog notices were also saved, separate from the update count.")
                }
            } else if !updates.isEmpty {
                EmptyPanel(icon: "checkmark", title: "Everything here is up to date", detail: "What you updated is listed under Recently updated. Check again to look for anything new.")
            } else {
                EmptyPanel(icon: model.updateReport == nil ? "arrow.down.circle" : "checkmark", title: model.updateReport == nil ? "Let’s see what’s new" : "No updates reported", detail: model.updateReport == nil ? "Available updates appear here after a check." : "See source coverage below. Sources that failed, aren’t installed, or aren’t supported have an unknown status.")
            }
        }
        if let latest = lastUpdated.first {
            ListSection("Recently updated", detail: latest.date.formatted(date: .abbreviated, time: .shortened)) {
                ForEach(lastUpdated) { entry in
                    HStack(spacing: 12) {
                        RowGlyph(symbol: entry.source == UpdateSource.npm.rawValue ? "terminal" : "app", size: 30)
                        RowText(title: entry.appName, subtitle: entry.source + (entry.detail.isEmpty ? "" : " · " + entry.detail))
                        Spacer()
                        if let version = entry.version { RowValue(text: version) }
                        Text(entry.date.formatted(date: .omitted, time: .shortened)).font(.captionText).foregroundStyle(Palette.muted)
                            .frame(minWidth: 62, alignment: .trailing)
                    }
                    .listRow(inset: 58)
                    .accessibilityElement(children: .combine)
                }
            }
            .accessibilityIdentifier("updates.lastUpdated")
        }
        if let report = model.updateReport {
            if !report.updaterNotices.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ListSection("Updated by the app itself", detail: "\(report.updaterNotices.count)") {
                        ForEach(report.updaterNotices) { notice in
                            HStack(spacing: 12) {
                                RowGlyph(symbol: "arrow.down.app", size: 30)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(notice.name).font(.rowTitle)
                                    versionLine(notice.installed, notice.available)
                                    Text((notice.compatibility == .compatible ? "Fits this Mac’s version" : "No macOS requirement stated")
                                         + (notice.publicKeyRecorded ? " · Signed feed" : " · No Sparkle key recorded"))
                                        .font(.smallText).foregroundStyle(Palette.faint)
                                        .help("Feed \(notice.feedURL.absoluteString)")
                                }
                                Spacer()
                                Button("Open \(notice.name)") { model.openAppUpdater(notice.appURL) }
                                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                                    .accessibilityIdentifier("updates.openUpdater.\(notice.bundleIdentifier)")
                            }
                            .listRow(inset: 58)
                        }
                    }
                    Footnote(text: "These versions come from each app’s own Sparkle feed. Viper doesn’t download or install them; open the app to use its updater.")
                }
            }
            if !report.catalogNotices.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ListSection("App Store notices", detail: "\(report.catalogNotices.count)") {
                        ForEach(report.catalogNotices) { notice in row(notice) }
                    }
                    Footnote(text: "Newer public catalog versions, unverified and left out of the update count. If the App Store shows Open, no update is offered to you there.")
                }
            }
        }
        if !ignored.isEmpty || model.updateReport != nil {
            VStack(alignment: .leading, spacing: 10) {
                if !ignored.isEmpty {
                    Disclosure("Ignored updates (\(ignored.count))") {
                        ListCard {
                            ForEach(ignored) { update in
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(update.name).font(.rowTitle)
                                        versionLine(update.installed, update.available)
                                    }
                                    Spacer()
                                    Button("Stop ignoring") { model.stopIgnoring(update) }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                                }
                                .listRow()
                            }
                        }.padding(.top, 8)
                    }.font(.captionText)
                }
                if let report = model.updateReport {
                    Disclosure("Source coverage") {
                        VStack(alignment: .leading, spacing: 10) {
                            ListCard {
                                ForEach(report.sources) { source in
                                    HStack(alignment: .top, spacing: 12) {
                                        Circle().fill(source.succeeded ? Palette.mint : Palette.yellow).frame(width: 6, height: 6).padding(.top, 6)
                                        RowText(title: source.name, subtitle: source.detail)
                                        Spacer()
                                    }
                                    .listRow()
                                }
                            }
                            if failedCount > 0 && !model.checkingUpdates {
                                Button("Retry failed sources (\(failedCount))") { model.retryFailedUpdateChecks() }
                                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(busy || model.updating)
                            }
                            if !report.notCovered.isEmpty {
                                Text("Not checked: " + report.notCovered.prefix(12).joined(separator: ", ")
                                     + (report.notCovered.count > 12 ? ", and \(report.notCovered.count - 12) more." : ".")
                                     + " These aren’t App Store, Homebrew, or Sparkle apps, so their updaters stay with the app.")
                                    .font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                            }
                        }.padding(.top, 8)
                    }.font(.captionText)
                }
                Footnote(text: "Update all covers eligible Homebrew and npm packages; Homebrew may update dependencies too. Updates can’t be rolled back. Ignored versions stay hidden until a newer one appears.")
            }
        }
    }

    private func versionLine(_ installed: String, _ available: String) -> some View {
        HStack(spacing: 6) {
            Text(installed).foregroundStyle(Palette.muted)
            Image(systemName: "arrow.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Palette.faint)
            Text(available).foregroundStyle(Palette.blue)
        }
        .font(.switzer(size: 11.5, weight: .medium)).monospacedDigit().lineLimit(1)
    }

    /// One row in the "Checking sources" card: waiting, working with its latest message, or done with a summary.
    private func phaseRow(_ source: UpdateSource) -> some View {
        let phase = model.updateSourcePhases[source] ?? .waiting
        let failed = phase == .finished && (model.updateReport?.sources.contains { $0.target?.source == source && !$0.succeeded } == true)
        return HStack(alignment: .top, spacing: 10) {
            Group {
                switch phase {
                case .waiting:
                    Circle().strokeBorder(Palette.faint, lineWidth: 1).frame(width: 14, height: 14)
                case .checking:
                    ScanPulse()
                case .finished:
                    Image(systemName: failed ? "exclamationmark" : "checkmark").font(.system(size: 10, weight: .bold))
                        .foregroundStyle(failed ? Palette.yellow : Palette.mint)
                }
            }
            .frame(width: 22, alignment: .center)
            VStack(alignment: .leading, spacing: 3) {
                Text(source.rawValue).font(.rowTitle)
                Text(phaseDetail(source, phase)).font(.captionText).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
    }

    private func phaseDetail(_ source: UpdateSource, _ phase: UpdateSourcePhase) -> String {
        switch phase {
        case .waiting: return "Waiting"
        case .checking(let message): return message
        case .finished:
            guard let report = model.updateReport else { return "Done" }
            let failed = report.sources.filter { $0.target?.source == source && !$0.succeeded }.count
            var parts: [String]
            if source == .appStore {
                let notices = report.catalogNotices.count
                parts = ["\(notices) catalog notice\(notices == 1 ? "" : "s")"]
            } else if source == .appUpdater {
                let notices = report.updaterNotices.count
                parts = ["\(notices) updater notice\(notices == 1 ? "" : "s")"]
            } else {
                let found = report.updates.filter { $0.source == source }.count
                parts = ["\(found) update\(found == 1 ? "" : "s") found"]
            }
            if failed > 0 { parts.append("\(failed) check\(failed == 1 ? "" : "s") failed") }
            return parts.joined(separator: ", ")
        }
    }

    /// "Update selected" takes the primary slot once anything is chosen; Update all demotes to secondary.
    @ViewBuilder private var updateButtons: some View {
        if !chosen.isEmpty {
            Button { request(chosen) } label: { Label("Update selected (\(chosen.count))", systemImage: "checkmark.circle") }
                .buttonStyle(ViperButtonStyle()).disabled(busy || model.checkingUpdates || model.updating)
                .help("Review and update only the selected Homebrew and npm packages.")
                .accessibilityIdentifier("updates.selected")
        }
        updateAllButton
    }

    private var updateAllButton: some View {
        let batch = searchQuery.isEmpty ? direct : visibleDirect
        let label = searchQuery.isEmpty
            ? (batch.isEmpty ? "Update all" : "Update all (\(batch.count))")
            : (batch.isEmpty ? "Update shown" : "Update shown (\(batch.count))")
        return Button { request(batch) } label: {
            Label(label, systemImage: "arrow.down.circle")
        }
        .buttonStyle(ViperButtonStyle(chosen.isEmpty ? .primary : .secondary))
        .disabled(batch.isEmpty || busy || model.checkingUpdates || model.updating)
        .help(searchQuery.isEmpty
              ? "Review and update all eligible Homebrew and npm packages."
              : "Review and update the eligible Homebrew and npm packages matching the current search.")
        .accessibilityIdentifier("updates.all")
    }

    private func row(_ update: AvailableUpdate) -> some View {
        let state = model.updateState(for: update)
        return UpdateRow(hoverable: true) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    if isEligible(update) {
                        Toggle(isOn: Binding(get: { selected.contains(update.ignoreKey) }, set: { on in
                            if on { selected.insert(update.ignoreKey) } else { selected.remove(update.ignoreKey) }
                        })) { EmptyView() }
                        .toggleStyle(.checkbox).labelsHidden()
                        .disabled(model.checkingUpdates || model.updating || busy)
                        .accessibilityLabel("Select \(update.name)")
                        .accessibilityIdentifier("updates.select.\(update.package)")
                    } else {
                        // Ineligible rows keep the same leading width so names stay aligned.
                        Toggle(isOn: .constant(false)) { EmptyView() }.toggleStyle(.checkbox).labelsHidden().hidden()
                    }
                    RowGlyph(symbol: update.source == .npm ? "terminal" : (update.source == .appStore ? "bag" : "shippingbox"), size: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(update.name).font(.rowTitle).lineLimit(1)
                            if PackageUpgrade(update)?.versionDelta?.hasPrefix("major") == true { Tag(text: "Major", color: Palette.peach) }
                            if update.source == .npm, let executable = update.executable, ShellEnvironment.isTerminalDefault(executable) == true {
                                Tag(text: "Used by Terminal")
                            }
                            if update.source == .appStore { Tag(text: "Unverified", color: Palette.yellow) }
                            if model.isInterruptedUpdate(update) { Tag(text: "Interrupted earlier", color: Palette.peach) }
                        }
                        versionLine(update.installed, update.available)
                        Text(sourceLine(update)).font(.smallText).foregroundStyle(Palette.faint).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if let state { Tag(text: state.label.capitalized, color: tagColor(state), pulse: state == .updating) }
                    if update.source != .appStore, state != .queued, state != .updating {
                        Button("Ignore") {
                            if model.updateSelection != nil { selected.remove(update.ignoreKey) }
                            model.ignoreUpdate(update)
                        }
                        .buttonStyle(ViperButtonStyle(.secondary, compact: true)).help("Hide version \(update.available) until a newer one appears. Ignoring doesn’t stop Homebrew upgrading it as a dependency.")
                    }
                    if update.source == .appStore {
                        Button("View in App Store") { if let url = update.storeURL { model.openExternal(url.absoluteString) } }
                            .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    } else if PackageUpgrade(update) == nil {
                        Text("Can’t be updated safely").font(.captionText).foregroundStyle(Palette.muted)
                    } else if state == nil || !(state?.isFinished == false) && !isDone(update) {
                        Button("Update") { request([update]) }
                            .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(busy || model.checkingUpdates || state == .queued || state == .updating)
                    }
                }
                if let item = model.updateQueue.last(where: { $0.id == update.id }) {
                    if item.state == .updating {
                        OperationProgressView(progress: item.progress ?? OperationProgress(phase: .preparing, detail: "Starting…"), startedAt: item.startedAt)
                            .padding(.leading, 72)
                    } else if item.state == .queued {
                        QueueWaitingLine(position: model.updateQueue.filter { $0.state == .queued || $0.state == .updating }.firstIndex { $0.id == item.id } ?? 1)
                            .padding(.leading, 72)
                    }
                }
                if let state, let detail = detail(state) {
                    Text(detail + (update.executable.map { " In \(displayPath($0.deletingLastPathComponent()))." } ?? ""))
                        .font(.captionText).foregroundStyle(Palette.muted).padding(.leading, 72)
                }
                if let note = terminalNote(update, finished: state?.isFinished == true) {
                    NoticeLine(text: note).padding(.leading, 72)
                }
                if let item = model.updateQueue.last(where: { $0.id == update.id }), !item.log.isEmpty, item.state.isFinished {
                    Disclosure("Package manager output", isExpanded: Binding(get: { expanded == update.id }, set: { expanded = $0 ? update.id : nil })) {
                        ScrollView {
                            Text(item.log).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled)
                                .foregroundStyle(Palette.muted)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        }
                        .frame(maxHeight: 160)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.well))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.line, lineWidth: 1).allowsHitTesting(false))
                        .padding(.top, 6)
                    }.font(.captionText).padding(.leading, 72)
                }
            }
        }
        .animation(Motion.smooth, value: state)
    }

    /// Explains when an npm update targets a copy that Terminal doesn't run, so `npm -v` there won't change.
    private func terminalNote(_ update: AvailableUpdate, finished: Bool) -> String? {
        guard update.source == .npm, let executable = update.executable, ShellEnvironment.isTerminalDefault(executable) == false,
              let terminal = ShellEnvironment.resolve("npm") else { return nil }
        let here = displayPath(executable.deletingLastPathComponent())
        let there = displayPath(terminal.deletingLastPathComponent())
        return finished
            ? "This updated the npm in \(here). Terminal runs npm from \(there), so commands there still use that copy."
            : "This is the npm in \(here). Terminal runs npm from \(there), so updating this copy won’t change what Terminal uses."
    }

    private func sourceLine(_ update: AvailableUpdate) -> String {
        update.source.rawValue + (update.isCask ? " app" : "") + (update.executable.map { " · " + displayPath($0.deletingLastPathComponent()) } ?? "") + (update.registryURL.map { " · " + ($0.host ?? $0.absoluteString) } ?? "") + (update.dependencies.isEmpty ? "" : " · \(update.dependencies.count) dep\(update.dependencies.count == 1 ? "" : "s"): \(update.dependencies.joined(separator: ", "))")
    }

    /// Asks to turn off read-only mode first when needed, so the Update button always responds.
    private func request(_ updates: [AvailableUpdate]) {
        pending = updates
        if model.settings.allowReviewedChanges { review = UpdateBatch(updates: updates) } else { enablingChanges = true }
    }

    private func isDone(_ update: AvailableUpdate) -> Bool {
        switch model.updateState(for: update) {
        case .updated?, .alreadyCurrent?: return true
        default: return false
        }
    }

    private func detail(_ state: UpdateState) -> String? {
        switch state {
        case .updated(let version): return "Now on \(version)."
        case .alreadyCurrent(let version): return "Already on \(version)."
        case .skipped(let reason), .failed(let reason): return reason
        case .cancelled: return "Cancelled before it started. Nothing changed."
        default: return nil
        }
    }

    private func tagColor(_ state: UpdateState) -> Color {
        switch state {
        case .updated, .alreadyCurrent: return Palette.mint
        case .failed, .skipped: return Palette.peach
        default: return Palette.blue
        }
    }

    private var progressTitle: String {
        let total = model.updateQueue.filter { $0.state != .cancelled }.count
        let done = model.updateQueue.filter { $0.state.isFinished && $0.state != .cancelled }.count
        return "Updating \(min(done + 1, total)) of \(total)…"
    }

    private var summary: String {
        guard let report = model.updateReport else { return "Ready to check" }
        let remaining = model.openUpdateCount
        if remaining > 0 { return "\(remaining) update\(remaining == 1 ? "" : "s") available" }
        if report.sources.contains(where: { !$0.succeeded }) { return "Check finished with gaps" }
        if !report.catalogNotices.isEmpty { return "No confirmed updates · App Store notices need verification" }
        return "No updates reported by checked sources"
    }
}

/// Row chrome for an update: hover wash plus the shared list-row padding and hairline.
private struct UpdateRow<Content: View>: View {
    var hoverable = true
    @ViewBuilder var content: Content
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        content
            .listRow(hovering: hoverable && hovering, inset: 60)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : Motion.hover, value: hovering)
    }
}
