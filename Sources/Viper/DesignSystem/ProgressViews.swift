import SwiftUI
import ViperCore

/// A blue progress line on a dark track. A soft highlight travels along the fill while work is
/// active, so a package manager that goes quiet still visibly reads as working.
struct ActivityBar: View {
    let fraction: Double
    var active = true
    var height: CGFloat = 4
    @State private var sweep = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let width = max(height, geometry.size.width * min(1, max(0, fraction)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule().fill(LinearGradient(colors: [Palette.beam, Palette.blue], startPoint: .leading, endPoint: .trailing))
                    .overlay {
                        if active && !reduceMotion {
                            LinearGradient(colors: [.clear, Color.white, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: 60)
                                .offset(x: sweep ? width : -60)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .clipShape(Capsule())
                        }
                    }
                    .shadow(color: Palette.beam.opacity(active ? 0.48 : 0), radius: 6)
                    .frame(width: width)
                    .animation(reduceMotion ? nil : Motion.snappy, value: fraction)
            }
        }
        .frame(height: height)
        .onAppear {
            guard active, !reduceMotion else { return }
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { sweep = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

/// Live feedback for one install or update: which step it is on, a progress bar, what the package manager
/// is doing, how much has downloaded, and how long it has been running.
struct OperationProgressView: View {
    let progress: OperationProgress
    let startedAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                ForEach(OperationProgress.Phase.allCases, id: \.self) { phase in
                    PhaseStep(phase: phase, current: progress.phase)
                    if phase != .verifying {
                        Rectangle().fill(phase < progress.phase ? Palette.blue.opacity(0.55) : Palette.line)
                            .frame(height: 1).frame(maxWidth: 28).padding(.horizontal, 6)
                    }
                }
                Spacer(minLength: 8)
                if let percent = progress.downloadFraction, progress.phase == .downloading {
                    Text("\(Int((percent * 100).rounded()))%").font(.switzer(size: 12, weight: .medium)).monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            ActivityBar(fraction: progress.overallFraction)
            HStack(spacing: 10) {
                Text(progress.detail.isEmpty ? progress.phase.title + "…" : progress.detail)
                    .font(.smallText).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
                    .contentTransition(.opacity)
                Spacer(minLength: 8)
                if let received = progress.downloadedBytes, progress.phase == .downloading {
                    Text(bytes(received) + " received")
                        .font(.smallLabel).monospacedDigit().foregroundStyle(Palette.ink.opacity(0.8))
                        .contentTransition(.numericText())
                }
                if let startedAt {
                    TimelineView(.periodic(from: startedAt, by: 1)) { context in
                        Text(Self.elapsed(from: startedAt, to: context.date))
                            .font(.smallText).monospacedDigit().foregroundStyle(Palette.faint)
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: PageMetrics.noticeRadius, style: .continuous).fill(Palette.well))
        .overlay(RoundedRectangle(cornerRadius: PageMetrics.noticeRadius, style: .continuous).strokeBorder(Palette.line, lineWidth: 1).allowsHitTesting(false))
        .animation(reduceMotion ? nil : Motion.smooth, value: progress)
        .transition(.opacity.combined(with: .move(edge: .top)))
        .accessibilityElement(children: .combine)
    }

    static func elapsed(from start: Date, to now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct PhaseStep: View {
    let phase: OperationProgress.Phase
    let current: OperationProgress.Phase
    @State private var lit = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let done = phase < current
        let active = phase == current
        HStack(spacing: 6) {
            ZStack {
                Circle().strokeBorder(Palette.ink.opacity(done || active ? 0 : 0.2), lineWidth: 1)
                if done {
                    Circle().fill(Palette.blue)
                    Image(systemName: "checkmark").font(.system(size: 6.5, weight: .heavy)).foregroundStyle(Palette.onAccent)
                } else if active {
                    Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
                    Circle().fill(Palette.blue).padding(3.5)
                        .shadow(color: Palette.beam, radius: lit ? 4 : 0)
                        .opacity(lit ? 1 : 0.5)
                }
            }
            .frame(width: 13, height: 13)
            Text(phase.title).font(.switzer(size: 11, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? Palette.ink : (done ? Palette.ink.opacity(0.7) : Palette.faint))
        }
        .onAppear { startPulse() }
        .onChange(of: current) { startPulse() }
    }

    private func startPulse() {
        guard phase == current, !reduceMotion else { lit = phase == current; return }
        lit = false
        withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { lit = true }
    }
}

/// Shown for items waiting their turn in a queue.
struct QueueWaitingLine: View {
    let position: Int
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "clock").font(.system(size: 11))
            Text(position <= 1 ? "Up next · starts when the current one finishes" : "Waiting · \(position) in line")
            Spacer()
        }
        .font(.switzer(size: 11.5)).foregroundStyle(Palette.muted)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: PageMetrics.controlRadius, style: .continuous).fill(Palette.well))
        .overlay(RoundedRectangle(cornerRadius: PageMetrics.controlRadius, style: .continuous).strokeBorder(Palette.line, lineWidth: 1).allowsHitTesting(false))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// Overall progress for a queue: finished items plus the active item's estimated completion.
struct QueueSummaryBar: View {
    let finished: Int
    let total: Int
    let current: OperationProgress?
    let title: String

    var body: some View {
        let fraction = total == 0 ? 0 : (Double(finished) + (current?.overallFraction ?? 0)) / Double(total)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.switzer(size: 12, weight: .medium))
                Spacer()
                Text("\(finished) of \(total) done").font(.smallText).monospacedDigit().foregroundStyle(Palette.muted)
                    .contentTransition(.numericText())
            }
            ActivityBar(fraction: fraction, height: 6)
        }
    }
}

/// A thin spinning arc shown while something reads or scans.
struct ScanPulse: View {
    var color: Color = Palette.blue
    var size: CGFloat = 16
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1.5)
            Circle().trim(from: 0, to: 0.28)
                .stroke(color, style: StrokeStyle(lineWidth: size > 40 ? 2.5 : 1.8, lineCap: .round))
                .rotationEffect(.degrees(spin ? 360 : 0))
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true }
        }
        .accessibilityLabel("Working")
    }
}
