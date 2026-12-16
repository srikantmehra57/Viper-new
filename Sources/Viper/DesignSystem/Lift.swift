import SwiftUI

/// A wide pool at the bottom of the workspace. Its footprint follows the control,
/// so lifting it a little gives feedback before the scan is committed.
struct LiftLight: View {
    let strength: Double

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            ZStack(alignment: .bottom) {
                EllipticalGradient(colors: [
                    Palette.beam.opacity(0.5), Color(hex: 0x275EDA).opacity(0.23), .clear
                ], center: .bottom, startRadiusFraction: 0, endRadiusFraction: 0.5)
                EllipticalGradient(colors: [
                    Color(hex: 0xB2DAFF), Color(hex: 0x599FFF).opacity(0.74),
                    Color(hex: 0x256BFF).opacity(0.37), .clear
                ], center: .bottom, startRadiusFraction: 0, endRadiusFraction: 0.49)
                .frame(width: width * 0.92, height: height * 0.65)
                LinearGradient(colors: [.clear, Palette.blue, .white, Palette.blue, .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: width * 0.65, height: 2).blur(radius: 2)
            }
        }
        .opacity(strength)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LiftPreference: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Only read-only checks opt into the gesture. A click, keyboard activation or
/// VoiceOver press calls the same action. A short or sideways drag cancels.
struct LiftButton: View {
    let title: String
    let action: () -> Void
    @GestureState private var translation: CGSize = .zero
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func progress(_ translation: CGSize) -> CGFloat {
        guard abs(translation.width) <= 60 else { return 0 }
        return min(1, max(0, -translation.height / 52))
    }

    var body: some View {
        let amount = enabled ? Self.progress(translation) : 0
        let raised = hover && enabled
        Button(action: action) {
            Label(title, systemImage: "magnifyingglass")
        }
        .buttonStyle(ViperButtonStyle())
        .offset(y: reduceMotion ? 0 : -amount * 52)
        .highPriorityGesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($translation) { event, offset, transaction in
                transaction.animation = nil
                offset = event.translation
            }
            .onEnded { event in
                if enabled && Self.progress(event.translation) == 1 { action() }
            })
        .onHover { hover = $0 }
        .accessibilityLabel(title)
        .accessibilityHint("Click or drag up to start.")
        .help("Click or drag up to start")
        .animation(reduceMotion ? nil : Motion.snappy, value: raised)
        .animation(reduceMotion ? nil : Motion.snappy, value: amount == 0)
        .preference(key: LiftPreference.self, value: max(amount, raised ? 0.35 : 0))
    }
}

struct CompletionBadge: View {
    let symbol: String
    let diameter: CGFloat
    var color: Color = Palette.mint

    var body: some View {
        Image(systemName: symbol).font(.system(size: diameter * 0.4, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: diameter, height: diameter)
            .background(color.opacity(0.12), in: Circle())
            .overlay(Circle().strokeBorder(color.opacity(0.28), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// Primary commands that modify the Mac stay explicit, labeled buttons.
struct BigActionButton: View {
    enum Role { case primary, stop, finish }
    let title: String
    var role: Role
    let action: () -> Void

    init(title: String, role: Role = .primary, action: @escaping () -> Void) {
        self.title = title
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if role == .stop {
                    Image(systemName: "stop.fill").font(.system(size: 10))
                }
                Text(title)
                if role == .primary {
                    Image(systemName: "arrow.right").font(.system(size: 12, weight: .semibold))
                }
            }
            .frame(minWidth: 82)
        }
        .buttonStyle(ViperButtonStyle(role == .stop ? .secondary : .primary))
        .accessibilityLabel(title)
    }
}

