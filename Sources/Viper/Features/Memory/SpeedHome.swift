import SwiftUI
import ViperCore

/// Speed's face: find apps holding memory you aren't using and free it in one press.
/// Process-by-process detail and login items are under Review details.
struct SpeedHome: View {
    @EnvironmentObject private var model: AppModel
    private let section = Page.memory

    private var state: MemoryState { model.memory }

    var body: some View {
        SectionPage(page: .memory) {
            Group {
                if state.working { working }
                else if !state.outcomes.isEmpty { done }
                else if state.loading && state.report == nil { scanning }
                else if let report = state.report { results(report) }
                else { idle }
            }
        } details: {
            MemoryView()
        }
    }

    private var idle: some View {
        HeroStack(section: section, title: "Free up memory",
                  subtitle: "See which apps are using memory while you’re away.",
                  button: AnyView(LiftButton(title: "Scan memory") { model.scanMemory() }
                    .accessibilityIdentifier("speed.scan"))) {
            FeatureBullets(bullets: [
                .init(icon: "memorychip", title: "Idle apps", detail: "Choose which apps to quit."),
                .init(icon: "gauge.with.dots.needle.33percent", title: "Memory pressure", detail: "Check current demand."),
                .init(icon: "power", title: "Startup items", detail: "See what opens at login."),
            ])
        } links: {
            EmptyView()
        }
    }

    private var scanning: some View {
        HeroStack(section: section, symbol: "magnifyingglass", active: true, title: "Measuring memory…",
                  subtitle: "Watching what’s running for a couple of seconds.",
                  button: AnyView(BigActionButton(title: "Stop", role: .stop) { model.cancelMemoryScan() })) {
            EmptyView()
        } links: {
            EmptyView()
        }
    }

    @ViewBuilder private func results(_ report: MemoryReport) -> some View {
        let targets = state.selectedCandidates
        let freeable = targets.reduce(UInt64(0)) { $0 + $1.footprint }
        if targets.isEmpty {
            HeroStack(section: section, symbol: report.candidates.isEmpty ? "checkmark" : "memorychip", title: report.candidates.isEmpty ? "Running smoothly" : "Choose apps to quit",
                      subtitle: report.candidates.isEmpty ? "Nothing is holding memory you’d want back."
                                                         : "Nothing selected. Choose apps in Review details.",
                      button: AnyView(LiftButton(title: "Scan memory") { model.scanMemory() })) {
                if let status = report.status { MemoryGauge(status: status) }
            } links: {
                SecondaryAction(title: model.expandedDetails.contains(.memory) ? "Hide details" : "Review details", icon: "list.bullet") {
                    model.toggleDetails(.memory)
                }
            }
        } else {
            HeroStack(section: section, symbol: "bolt", title: "Free up memory",
                      subtitle: "Quit \(targets.count) app\(targets.count == 1 ? "" : "s") you’re not using. They close normally and ask to save if needed.",
                      button: AnyView(BigActionButton(title: "Quit selected") { model.withChangeConsent { model.stopSelectedMemory() } }
                        .accessibilityIdentifier("speed.freeUp"))) {
                VStack(spacing: 20) {
                    BigFigure(value: memoryBytes(freeable), caption: "can be freed")
                    InfoCard(width: 420) {
                        ForEach(Array(targets.prefix(4).enumerated()), id: \.element.id) { index, candidate in
                            if index > 0 { InfoCardDivider() }
                            HStack(spacing: 12) {
                                Text(candidate.name).font(.copy).lineLimit(1)
                                Spacer(minLength: 12)
                                Text(memoryBytes(candidate.footprint)).font(.rowTitle).monospacedDigit()
                                    .foregroundStyle(Palette.muted)
                            }
                            .padding(.vertical, 11)
                        }
                        if targets.count > 4 {
                            InfoCardDivider()
                            Text("and \(targets.count - 4) more").font(.captionText).foregroundStyle(Palette.muted).padding(.vertical, 10)
                        }
                    }
                    if let status = report.status { MemoryGauge(status: status) }
                }
            } links: {
                SecondaryAction(title: model.expandedDetails.contains(.memory) ? "Hide details" : "Choose apps", icon: "list.bullet") {
                    model.toggleDetails(.memory)
                }
            }
        }
    }

    private var working: some View {
        HeroStack(section: section, symbol: "bolt", active: true, title: "Freeing up memory…",
                  subtitle: state.progress.isEmpty ? "Asking apps to quit." : state.progress) {
            EmptyView()
        } links: {
            EmptyView()
        }
    }

    private var done: some View {
        let freed = state.outcomes.reduce(UInt64(0)) { total, outcome in
            if case .stopped(let estimate) = outcome.result { return total + estimate }
            return total
        }
        let stopped = state.outcomes.filter { $0.result.succeeded }.count
        let refused = state.outcomes.count - stopped
        var subtitle = stopped == 0 ? "Nothing needed to close." : "Quit \(stopped) app\(stopped == 1 ? "" : "s") and freed about \(memoryBytes(freed))."
        if refused > 0 { subtitle += " \(refused) didn’t close; you can review \(refused == 1 ? "it" : "them") in the details." }
        return HeroStack(section: section, symbol: "checkmark", title: "Memory review complete", subtitle: subtitle,
                         button: AnyView(BigActionButton(title: "Done", role: .finish) {
                             model.memory.outcomes = []
                             model.scanMemory(refreshing: true)
                         })) {
            EmptyView()
        } links: {
            if refused > 0 {
                SecondaryAction(title: "Review details", icon: "list.bullet") { model.setDetails(.memory, expanded: true) }
            }
        }
    }

}

/// Used versus total memory with a plain-language pressure label.
struct MemoryGauge: View {
    let status: MemoryStatus

    var body: some View {
        let fraction = status.total > 0 ? Double(status.used) / Double(status.total) : 0
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(pressureColor).frame(width: 6, height: 6)
                Text("\(memoryBytes(status.used)) of \(memoryBytes(status.total)) in use · \(pressureLabel)")
                    .font(.switzer(size: 12, weight: .medium)).foregroundStyle(Palette.muted)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.1))
                    Capsule().fill(status.pressure == .normal ? Color.white.opacity(0.85) : pressureColor)
                        .frame(width: max(4, geometry.size.width * fraction))
                }
            }
            .frame(width: 200, height: 3)
        }
        .accessibilityElement(children: .combine)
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
}
