import SwiftUI
import ViperCore

/// Health's face: a single verdict about the Mac and the few things worth a look. Readings, hardware,
/// and coverage notes are under Review details.
struct HealthHome: View {
    @EnvironmentObject private var model: AppModel
    private let section = Page.system

    var body: some View {
        SectionPage(page: .system) {
            Group {
                if let snapshot = model.systemState.snapshot { results(snapshot) }
                else if model.readingSystem { reading }
                else { idle }
            }
        } details: {
            SystemView()
        }
        .onAppear { model.loadSystemIfNeeded() }
    }

    private var idle: some View {
        HeroStack(section: section, title: "Check your Mac’s health",
                  subtitle: model.systemState.message ?? "A quick look at your battery, storage, memory, and temperature.",
                  button: AnyView(LiftButton(title: "Check health") { model.refreshSystem() })) {
            EmptyView()
        } links: {
            EmptyView()
        }
    }

    private var reading: some View {
        HeroStack(section: section, symbol: "stethoscope", active: true, title: "Checking your Mac…",
                  subtitle: "Reading hardware and health signals.",
                  button: AnyView(BigActionButton(title: "Stop", role: .stop) { model.cancelSystemReading() })) {
            EmptyView()
        } links: {
            EmptyView()
        }
    }

    private func results(_ snapshot: SystemSnapshot) -> some View {
        let concerns = SystemHealth.concerns(snapshot)
        return HeroStack(section: section, symbol: concerns.isEmpty ? "checkmark" : "stethoscope", active: model.readingSystem,
                         title: concerns.isEmpty ? "Health overview" : "\(concerns.count) thing\(concerns.count == 1 ? "" : "s") to look at",
                         subtitle: snapshot.hardware.modelName.map { "\($0) · checked \(snapshot.checkedAt.formatted(date: .omitted, time: .shortened))" }) {
            VStack(spacing: 16) {
                InfoCard(width: 460) {
                    if let battery = snapshot.battery, let charge = battery.chargePercent {
                        stat("Battery", "\(charge)%", battery.maximumCapacityPercent.map { "\($0)% capacity" })
                        InfoCardDivider()
                    }
                    if let memory = snapshot.memory {
                        stat("Memory in use", memoryBytes(memory.used), "of \(memoryBytes(memory.total))")
                    }
                    if let capacity = model.capacity {
                        if snapshot.memory != nil { InfoCardDivider() }
                        stat("Free space", bytes(capacity.availableBytes), "of \(bytes(capacity.totalBytes))")
                    }
                }
                if !concerns.isEmpty {
                    InfoCard(width: 460) {
                        ForEach(Array(concerns.prefix(3).enumerated()), id: \.element.id) { index, concern in
                            if index > 0 { InfoCardDivider() }
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Circle().fill(color(concern.severity)).frame(width: 6, height: 6).frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(concern.title).font(.copy)
                                    Text(concern.detail).font(.captionText).foregroundStyle(Palette.muted)
                                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 12)
                        }
                    }
                }
            }
        } links: {
            SecondaryAction(title: "Check again", icon: "arrow.clockwise") { model.refreshSystem() }
                .disabled(model.readingSystem)
            SecondaryAction(title: model.expandedDetails.contains(.system) ? "Hide details" : "Review details", icon: "list.bullet") {
                model.toggleDetails(.system)
            }
        }
    }

    private func stat(_ title: String, _ value: String, _ caption: String?) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.copy).foregroundStyle(Palette.muted)
            Spacer(minLength: 12)
            Text(value).font(.rowTitle).monospacedDigit()
            if let caption { Text(caption).font(.captionText).foregroundStyle(Palette.faint) }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func color(_ severity: SystemHealth.Severity) -> Color {
        switch severity {
        case .advice: return Palette.blue
        case .attention: return Palette.yellow
        case .critical: return Palette.peach
        }
    }
}
