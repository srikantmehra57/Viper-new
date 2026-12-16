import AppKit
import SwiftUI
import ViperCore

struct MemoryView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirming = false

    var body: some View {
        let state = model.memory
        PageHeading("Memory and startup", subtitle: "Apps and background processes holding memory you aren’t using.") {
            if state.loading {
                Button("Cancel scan") { model.cancelMemoryScan(); model.stopLiveMemoryUpdates() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
            } else {
                Button { model.scanMemory(); model.startLiveMemoryUpdates() } label: { Label(state.report == nil ? "Scan" : "Scan again", systemImage: "arrow.clockwise") }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(state.working)
            }
        }
        .onAppear { model.startLiveMemoryUpdates() }
        .onDisappear { model.stopLiveMemoryUpdates() }
        if state.loading {
            HStack(spacing: 10) {
                ScanPulse()
                Text("Sampling processes twice, two seconds apart…").font(.copy).foregroundStyle(Palette.muted)
            }
            .padding(.vertical, 6)
        }
        if let status = state.report?.status { MemoryStatusCard(status: status, live: model.memoryRefreshTask != nil) }
        else if state.report != nil {
            NoticeLine(text: "Whole-machine memory totals and pressure couldn’t be read from macOS.")
        }
        if !state.outcomes.isEmpty { MemoryResultCard() }
        if let report = state.report {
            if report.candidates.isEmpty && !state.loading {
                EmptyPanel(icon: "checkmark", title: "Nothing worth quitting",
                           detail: "Everything using meaningful memory is either in use, used often, or owned by macOS.")
            } else if !report.candidates.isEmpty {
                actionBar(state)
                sections(state, report: report)
            }
        } else if !state.loading {
            EmptyPanel(icon: "memorychip", title: "Ready when you are",
                       detail: state.message ?? "Scan to see what’s holding memory. Nothing quits until you confirm.")
        }
        StartupSection()
        Footnote(text: "macOS processes, anything launchd restarts, the app you’re using, and apps you open often are never offered. Apps quit normally and can ask to save.")
    }

    private func actionBar(_ state: MemoryState) -> some View {
        let count = state.selection.count
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(state.working ? state.progress : (count == 0 ? "Nothing selected" : "\(count) selected · about \(memoryBytes(state.selectedFootprint))"))
                    .font(.switzer(size: 15, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                Text(model.settings.allowReviewedChanges
                     ? "Apps quit normally and may ask to save. Background processes get a stop request."
                     : "Allow reviewed changes in Settings before quitting apps.")
                    .font(.captionText).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 12)
            if state.working { ScanPulse() }
            Button { confirming = true } label: { Label("Quit selected", systemImage: "power") }
                .buttonStyle(ViperButtonStyle())
                .disabled(count == 0 || state.working || model.maintenanceBusy || model.installing || !model.settings.allowReviewedChanges)
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
        .background(TileSurface(highlighted: count > 0, radius: PageMetrics.cardRadius))
        .confirmationDialog("Quit \(count) item\(count == 1 ? "" : "s")?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Quit", role: .destructive) { model.withChangeConsent { model.stopSelectedMemory() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Apps quit normally and may ask you to save. Background processes get a stop request. Nothing is force quit unless you ask.")
        }
    }

    private func sections(_ state: MemoryState, report: MemoryReport) -> some View {
        VStack(alignment: .leading, spacing: PageMetrics.sectionSpacing) {
            MemorySection(title: "Recommended", candidates: report.recommended, state: state)
            MemorySection(title: "Your call", candidates: report.optional, state: state)
            VStack(alignment: .leading, spacing: 10) {
                if !report.kept.isEmpty {
                    Disclosure("Kept (\(report.kept.count)) — found, but not offered") {
                        ListCard {
                            ForEach(report.kept) { kept in
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    RowText(title: kept.name, subtitle: kept.reason)
                                    Spacer()
                                    RowValue(text: memoryBytes(kept.footprint), muted: true)
                                }
                                .listRow()
                            }
                        }
                        .padding(.top, 8)
                    }.font(.captionText)
                }
                Footnote(text: footer(report))
            }
        }
    }

    private func footer(_ report: MemoryReport) -> String {
        var text = "\(report.smallProcessCount) small processes use about \(memoryBytes(report.smallProcessBytes)) in total and aren’t listed."
        if report.otherUserProcesses > 0 {
            text += " \(report.otherUserProcesses) processes belong to macOS or other users and aren’t shown."
        }
        text += " Updated \(report.sampledAt.formatted(date: .omitted, time: .standard))."
        return text
    }
}

private struct MemorySection: View {
    @EnvironmentObject private var model: AppModel
    let title: String
    let candidates: [MemoryCandidate]
    let state: MemoryState

    var body: some View {
        if !candidates.isEmpty {
            let allSelected = candidates.allSatisfy { state.selection.contains($0.id) }
            ListSection(title, detail: "\(candidates.count) · \(memoryBytes(candidates.reduce(0) { $0 + $1.footprint }))") {
                Button(allSelected ? "Deselect all" : "Select all") { model.setMemoryCandidates(candidates, selected: !allSelected) }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(state.working)
            } content: {
                LazyVStack(spacing: 0) {
                    ForEach(candidates) { candidate in
                        MemoryRow(candidate: candidate, selected: state.selection.contains(candidate.id)) { model.toggleMemoryCandidate(candidate) }
                    }
                }
            }
        }
    }
}

private struct MemoryRow: View {
    let candidate: MemoryCandidate
    let selected: Bool
    let toggle: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Toggle(isOn: Binding(get: { selected }, set: { _ in toggle() })) { EmptyView() }
                .toggleStyle(.checkbox).accessibilityLabel("Include \(candidate.name)")
            icon.frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(candidate.name).font(.rowTitle).lineLimit(1).truncationMode(.middle)
                    ForEach(candidate.listeningPorts, id: \.self) { Tag(text: ":\($0)") }
                    if isBackground { Tag(text: "Background", color: Palette.yellow) }
                    if candidate.hasTerminal { Tag(text: "Terminal") }
                }
                Text(candidate.reasons.joined(separator: " · ")).font(.captionText).foregroundStyle(Palette.muted)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let note = candidate.note {
                    Text(note).font(.smallText).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            RowValue(text: memoryBytes(candidate.footprint), muted: !selected)
        }
        .listRow(hovering: hovering, inset: 44)
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture { toggle() }
    }

    private var isBackground: Bool {
        guard case .app = candidate.kind else { return true }
        return candidate.cpuPercent >= 5 || candidate.wakeupsPerSecond >= 50
    }

    @ViewBuilder private var icon: some View {
        if let bundle = candidate.bundlePath {
            AppIconView(path: bundle, size: 28)
        } else {
            RowGlyph(symbol: "terminal", size: 28)
        }
    }
}

/// Whole-machine memory: key figures, a segmented bar, and pressure. Marked live while ticks refresh the page.
private struct MemoryStatusCard: View {
    let status: MemoryStatus
    var live = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    (Text(memoryBytes(status.used)).foregroundStyle(Palette.ink) + Text(" of \(memoryBytes(status.total))").foregroundStyle(Palette.faint))
                        .font(.pageTitle).tracking(-0.8).monospacedDigit()
                    Text(interpretation).font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if live { Tag(text: "Live", color: Palette.mint, pulse: true) }
                Tag(text: pressureLabel, color: pressureColor)
            }
            MemoryBar(status: status)
            HStack(spacing: 16) {
                legend("App", MemoryBar.appColor)
                legend("Wired", MemoryBar.wiredColor)
                legend("Compressed", MemoryBar.compressedColor)
                legend("Cached", MemoryBar.cachedColor)
                Spacer()
                if status.swapUsed > 0 {
                    Text("Swap \(memoryBytes(status.swapUsed))").font(.smallText).monospacedDigit().foregroundStyle(Palette.muted)
                }
            }
        }
        .padding(20)
        .background(TileSurface(radius: PageMetrics.cardRadius))
    }

    private var pressureLabel: String {
        switch status.pressure {
        case .normal: return "Relaxed"
        case .warning: return "Under strain"
        case .critical: return "Struggling"
        }
    }

    private var pressureColor: Color {
        switch status.pressure {
        case .normal: return Palette.mint
        case .warning: return Palette.yellow
        case .critical: return Palette.peach
        }
    }

    private var interpretation: String {
        status.pressure == .normal
            ? "Memory pressure is normal. macOS uses spare memory as cache, so quitting apps now is optional."
            : "Your Mac is short on memory and is compressing or swapping. Freeing the items below will help."
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Swatch(color: color, size: 6)
            Text(name).font(.smallText).foregroundStyle(Palette.muted)
        }
    }
}

/// One track segmented into app / wired / compressed / cached.
private struct MemoryBar: View {
    static var appColor: Color { Palette.series[0] }
    static var wiredColor: Color { Palette.series[4] }
    static var compressedColor: Color { Palette.series[3] }
    static var cachedColor: Color { Palette.seriesRest }
    let status: MemoryStatus
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let overhead = status.wired + status.compressed
            let app = status.used > overhead ? status.used - overhead : 0
            let segments: [(bytes: UInt64, color: Color)] = [
                (app, Self.appColor), (status.wired, Self.wiredColor),
                (status.compressed, Self.compressedColor), (status.cached, Self.cachedColor)
            ].filter { $0.bytes > 0 }
            let sum = segments.reduce(UInt64(0)) { $0 + $1.bytes }
            let denominator = max(status.total, sum, 1)
            let spacing: CGFloat = 2
            let usableWidth = max(0, geometry.size.width - CGFloat(max(0, segments.count - 1)) * spacing)
            ZStack(alignment: .leading) {
                FlatTrack(radius: 2)
                HStack(spacing: spacing) {
                    ForEach(segments.indices, id: \.self) { index in
                        let width = shown ? usableWidth * CGFloat(segments[index].bytes) / CGFloat(denominator) : 0
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(segments[index].color).frame(width: width)
                    }
                }
            }
        }
        .frame(height: 8)
        .onAppear {
            if reduceMotion { shown = true } else { withAnimation(.spring(response: 1.1, dampingFraction: 0.86).delay(0.15)) { shown = true } }
        }
    }
}

/// What happened: stopped count + freed estimate, survivors with a force-quit offer, and reasons for skips.
private struct MemoryResultCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var forcing: MemoryStopOutcome?

    var body: some View {
        let outcomes = model.memory.outcomes
        let stopped = outcomes.filter { $0.result.succeeded }
        let survivors = outcomes.filter { $0.result.needsForce }
        let problems = outcomes.filter { !$0.result.succeeded && !$0.result.needsForce }
        let freed = stopped.reduce(Int64(0)) { sum, outcome in
            if case .stopped(let estimate) = outcome.result { return sum + Int64(estimate) }
            return sum
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                RowGlyph(symbol: problems.isEmpty && survivors.isEmpty ? "checkmark" : "exclamationmark", size: 34,
                         tint: problems.isEmpty && survivors.isEmpty ? Palette.mint : Palette.yellow)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Stopped \(stopped.count) item\(stopped.count == 1 ? "" : "s") · freed about \(memoryBytes(UInt64(max(0, freed))))")
                        .font(.switzer(size: 14, weight: .semibold))
                    Text(problems.isEmpty && survivors.isEmpty ? "Everything asked to stop has stopped."
                         : "\(survivors.count + problems.count) item\(survivors.count + problems.count == 1 ? "" : "s") need a decision.")
                        .font(.captionText).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button("Done") { model.memory.outcomes = [] }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            ForEach(survivors) { outcome in
                HStack(spacing: 12) {
                    Circle().fill(Palette.yellow).frame(width: 6, height: 6)
                    RowText(title: outcome.candidate.name, subtitle: "Still running — it may be waiting for you to save, or it ignored the stop request.")
                    Spacer()
                    Button { forcing = outcome } label: { Label("Force quit", systemImage: "bolt") }
                        .buttonStyle(ViperButtonStyle(.danger, compact: true))
                }
                .listRow()
            }
            ForEach(problems) { outcome in
                HStack(spacing: 12) {
                    Circle().fill(Palette.yellow).frame(width: 6, height: 6)
                    RowText(title: outcome.candidate.name, subtitle: reason(outcome))
                    Spacer()
                }
                .listRow()
            }
        }
        .background(TileSurface(radius: PageMetrics.cardRadius))
        .clipShape(RoundedRectangle(cornerRadius: PageMetrics.cardRadius, style: .continuous))
        .confirmationDialog("Force quit \(forcing?.candidate.name ?? "")?", isPresented: Binding(get: { forcing != nil }, set: { if !$0 { forcing = nil } }), titleVisibility: .visible) {
            if let forcing {
                Button("Force quit", role: .destructive) { model.forceQuitMemory(forcing); self.forcing = nil }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Force quitting can lose unsaved work.")
        }
    }
}

private func reason(_ outcome: MemoryStopOutcome) -> String {
    switch outcome.result {
    case .skipped(let reason), .failed(let reason): return reason
    default: return ""
    }
}

func memoryBytes(_ count: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(clamping: count), countStyle: .memory)
}
