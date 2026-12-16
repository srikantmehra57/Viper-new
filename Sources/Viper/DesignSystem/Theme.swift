import AppKit
import SwiftUI
import ViperCore

/// Graphite canvas with a blue action tint and semantic status colors.
/// Independent data series and warnings have their own colors.
enum Palette {
    private(set) static var theme: ThemeChoice = .space
    static func activate(_ theme: ThemeChoice) { self.theme = theme }

    static let paper = Color(hex: 0x08090B)
    static let canvas = Color(hex: 0x0F1012)
    static let well = Color(hex: 0x0B0C0E)
    static let surface = Color(hex: 0x16181C)
    static let elevated = Color(hex: 0x22252B)
    static let ink = Color(hex: 0xF6F7FA)
    static let muted = Color(hex: 0xAFB2BA)
    static let faint = Color(hex: 0x9397A1)
    static let onAccent = Color(hex: 0x111318)
    static let line = Color.white.opacity(0.08)
    static let edge = Color.white.opacity(0.07)
    static let lineStrong = Color.white.opacity(0.15)
    static let hover = Color.white.opacity(0.05)
    static let selection = blue.opacity(0.13)
    static let blue = Color(hex: 0x94C2FF)
    static let beam = Color(hex: 0x3983FF)
    static let slate = muted
    static let mint = Color(hex: 0x85DCBC)
    static let yellow = Color(hex: 0xFFCE87)
    static let peach = Color(hex: 0xFF999C)
    static let orange = Color(hex: 0xF8AB79)
    static let lavender = Color(hex: 0xBAADFF)
    static let rose = Color(hex: 0xEB91B1)
    static let teal = Color(hex: 0x74D3E9)

    static let action = Color(hex: 0x1862CF)
    static let titleGradient = LinearGradient(colors: [.white, Color(hex: 0xCBD0D9)], startPoint: .top, endPoint: .bottom)
    static let series = [blue, mint, rose, lavender, yellow, teal, Color(hex: 0xC2DC96), orange]
    static let seriesRest = Color(hex: 0x818795)

    static func category(_ value: StorageCategory) -> Color {
        switch value {
        case .applications: return series[0]
        case .documents: return series[1]
        case .images: return series[2]
        case .video: return series[3]
        case .audio: return series[4]
        case .archives: return series[5]
        case .development: return series[6]
        case .other: return seriesRest
        }
    }

    static func catalog(_ value: CatalogCategory) -> Color {
        switch value {
        case .developer: return series[6]
        case .ai: return series[0]
        case .audio: return series[4]
        case .video: return series[3]
        case .gaming: return peach
        case .browsers: return series[1]
        case .design: return series[5]
        case .utilities: return seriesRest
        case .productivity: return orange
        case .communication: return series[7]
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}

extension Font {
    static let display = Font.switzer(size: 35, weight: .medium)
    static let pageTitle = Font.switzer(size: 29, weight: .semibold)
    static let sheetTitle = Font.switzer(size: 23, weight: .semibold)
    static let cardTitle = Font.switzer(size: 16, weight: .semibold)
    static let rowTitle = Font.switzer(size: 14, weight: .medium)
    static let copy = Font.switzer(size: 13)
    static let captionText = Font.switzer(size: 12)
    static let control = Font.switzer(size: 13, weight: .medium)
    static let smallLabel = Font.switzer(size: 11, weight: .medium)
    static let smallText = Font.switzer(size: 11)
    static let compactControl = Font.switzer(size: 12, weight: .semibold)
}

enum Motion {
    static let snappy = Animation.smooth(duration: 0.2)
    static let smooth = Animation.easeInOut(duration: 0.24)
    static let hover = Animation.easeOut(duration: 0.14)
}

struct TileSurface: View {
    var highlighted = false
    var radius: CGFloat = PageMetrics.cardRadius

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(Palette.surface)
            .overlay(shape.fill(highlighted ? Palette.blue.opacity(0.07) : .clear).allowsHitTesting(false))
            .overlay(shape.strokeBorder(highlighted ? Palette.blue.opacity(0.28) : Palette.line, lineWidth: 1).allowsHitTesting(false))
    }
}

extension View {
    func noticeBackground(_ color: Color, radius: CGFloat = PageMetrics.noticeRadius) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(color.opacity(0.09)))
            .overlay(shape.strokeBorder(color.opacity(0.22), lineWidth: 1).allowsHitTesting(false))
    }
}

/// Tracks the pointer separately so only a light layer re-renders while the mouse moves.
final class PointerTracker: ObservableObject {
    @Published private(set) var location: CGPoint?

    func updateLocation(_ point: CGPoint?) {
        // Repeated hover events must not invalidate the light layer while the pointer is still.
        guard location != point else { return }
        location = point
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(PageMetrics.cardPadding).frame(maxWidth: .infinity, alignment: .leading)
            .background(TileSurface())
    }
}

enum ButtonTone {
    case primary, secondary, accent, danger, warning

    var foreground: Color {
        switch self {
        case .primary: .white
        case .secondary: Palette.ink
        case .accent: Palette.blue
        case .danger: Palette.peach
        case .warning: Palette.yellow
        }
    }

    func fill(hovered: Bool) -> Color {
        switch self {
        case .primary: hovered ? Color(hex: 0x206FE0) : Palette.action
        case .secondary: Color.white.opacity(hovered ? 0.11 : 0.065)
        case .accent: Palette.blue.opacity(hovered ? 0.18 : 0.10)
        case .danger: Palette.peach.opacity(hovered ? 0.20 : 0.12)
        case .warning: Palette.yellow.opacity(hovered ? 0.20 : 0.12)
        }
    }

    func border(hovered: Bool) -> Color {
        switch self {
        case .primary: Color.white.opacity(hovered ? 0.22 : 0.14)
        case .secondary: Color.white.opacity(hovered ? 0.18 : 0.11)
        case .accent: Palette.blue.opacity(hovered ? 0.34 : 0.24)
        case .danger: Palette.peach.opacity(hovered ? 0.36 : 0.26)
        case .warning: Palette.yellow.opacity(hovered ? 0.36 : 0.26)
        }
    }
}

enum ControlMetrics {
    static let height: CGFloat = 36
    static let compactHeight: CGFloat = 30
    static let spacing: CGFloat = 8
}

/// All standalone commands share one shape, label layout and focus treatment.
struct ViperButtonStyle: ButtonStyle {
    private let tone: ButtonTone
    private let compact: Bool
    private let symbolOnly: Bool

    init(_ tone: ButtonTone = .primary, compact: Bool = false, symbolOnly: Bool = false) {
        self.tone = tone
        self.compact = compact || symbolOnly
        self.symbolOnly = symbolOnly
    }

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, style: self)
    }

    private struct BodyView: View {
        let configuration: ButtonStyle.Configuration
        let style: ViperButtonStyle
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovered = false

        var body: some View {
            let height = style.compact ? ControlMetrics.compactHeight : ControlMetrics.height
            let activeHover = hovered && enabled
            configuration.label
                .font(style.compact ? .compactControl : .switzer(size: 13.5, weight: .semibold))
                .labelStyle(TightLabelStyle())
                .lineLimit(1).fixedSize()
                .padding(.horizontal, style.symbolOnly ? 0 : (style.compact ? 12 : 17))
                .frame(width: style.symbolOnly ? height : nil, height: height)
                .foregroundStyle(enabled ? style.tone.foreground : Palette.muted)
                .background(Capsule().fill(enabled ? style.tone.fill(hovered: activeHover) : Color.white.opacity(0.04)))
                .overlay(Capsule().strokeBorder(enabled ? style.tone.border(hovered: activeHover) : Palette.line, lineWidth: 1).allowsHitTesting(false))
                .opacity(!enabled ? 0.55 : configuration.isPressed ? 0.78 : 1)
                .contentShape(Capsule())
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : Motion.hover, value: hovered)
                .modifier(FocusHalo(kind: .capsule))
        }
    }
}

private struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 10.5, weight: .semibold))
            configuration.title
        }
    }
}

/// Visible keyboard focus for custom controls. The system ring is not drawn for these button styles.
struct FocusHalo: ViewModifier {
    enum Kind { case capsule, circle, rounded(CGFloat) }
    var kind: Kind
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        content.overlay {
            if focused {
                ring.padding(-3).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var ring: some View {
        let color = Palette.blue
        switch kind {
        case .capsule: Capsule(style: .continuous).strokeBorder(color, lineWidth: 1.5)
        case .circle: Circle().strokeBorder(color, lineWidth: 1.5)
        case .rounded(let radius): RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(color, lineWidth: 1.5)
        }
    }
}

// MARK: - Labels and headings

struct Tag: View {
    let text: String
    var color: Color = Palette.slate
    var pulse = false

    var body: some View {
        HStack(spacing: 5) {
            if pulse { ScanPulse(color: color).scaleEffect(0.72).frame(width: 12, height: 12) }
            Text(text).font(.switzer(size: 11.5, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8).frame(height: 22)
        .background(color.opacity(0.09), in: Capsule())
    }
}

/// The top of every list or detail page: title, one line of context, and the page's actions on the right.
struct PageHeading<Actions: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder var actions: Actions

    init(_ title: String, subtitle: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.subtitle = subtitle
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text(title).font(.pageTitle).tracking(-0.8)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).font(.copy).foregroundStyle(Palette.muted)
                        .lineLimit(3).truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            HStack(spacing: ControlMetrics.spacing) { actions }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 2)
    }
}

extension PageHeading where Actions == EmptyView {
    init(_ title: String, subtitle: String? = nil) { self.init(title, subtitle: subtitle) { EmptyView() } }
}

struct InfoLine: View {
    let text: String
    var icon = "info.circle"
    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: icon).foregroundStyle(Palette.faint)
        }
        .font(.captionText).foregroundStyle(Palette.muted)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct EmptyPanel: View {
    var framed = true
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 16) {
            HairlineGlyph(symbol: icon, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.cardTitle)
                Text(detail).font(.copy).foregroundStyle(Palette.muted).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(framed ? PageMetrics.cardPadding : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { if framed { TileSurface() } }
        .accessibilityElement(children: .combine)
    }
}

struct HairlineGlyph: View {
    let symbol: String
    var size: CGFloat = 44
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.4, weight: .medium))
            .foregroundStyle(Palette.blue)
            .frame(width: size, height: size)
            .background(Palette.selection, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(Palette.blue.opacity(0.18), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

struct Swatch: View {
    let color: Color
    var size: CGFloat = 7
    var body: some View { Circle().fill(color).frame(width: size, height: size) }
}

struct FlatTrack: View {
    var radius: CGFloat = 3
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.lineStrong)
    }
}

struct SheetBackground: View {
    var body: some View {
        Palette.canvas
            .ignoresSafeArea()
    }
}

struct GlowDivider: View {
    var vertical = false
    var body: some View {
        if vertical { Rectangle().fill(Palette.line).frame(width: 1) }
        else { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}
