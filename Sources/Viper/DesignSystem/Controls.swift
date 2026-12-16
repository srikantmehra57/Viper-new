import AppKit
import SwiftUI

/// Shared recessed field surface with hover and keyboard focus rings.
struct FieldSurface: View {
    var focused = false
    var hovering = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PageMetrics.controlRadius, style: .continuous)
        shape.fill(Palette.well)
            .overlay(shape.fill(hovering ? Palette.hover : .clear).allowsHitTesting(false))
            .overlay(shape.strokeBorder(focused ? Palette.blue : (hovering ? Palette.lineStrong : Palette.line), lineWidth: focused ? 1.5 : 1).allowsHitTesting(false))
    }
}

struct SearchField: View {
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool
    @Environment(\.flatLayout) private var flatLayout
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium))
                .foregroundStyle(focused ? Palette.blue : Palette.muted)
            if flatLayout {
                // ImageRenderer cannot render the AppKit-backed text field.
                Text(text.isEmpty ? placeholder : text).font(.copy).lineLimit(1)
                    .foregroundStyle(text.isEmpty ? Palette.faint : Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(placeholder, text: $text).textFieldStyle(.plain).focused($focused)
                    .font(.copy).accessibilityLabel(placeholder)
            }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Palette.muted).help("Clear search").accessibilityLabel("Clear search")
                    .transition(.scale.combined(with: .opacity))
            }
        }.padding(.horizontal, 13).frame(height: ControlMetrics.height)
            .background(FieldSurface(focused: focused, hovering: hovering))
            .animation(reduceMotion ? nil : Motion.hover, value: focused)
            .animation(reduceMotion ? nil : Motion.snappy, value: text.isEmpty)
            .onHover { hovering = $0 }
    }
}

struct ViperSelect<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(String, Value)]
    @State private var expanded = false
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button { expanded.toggle() } label: {
            HStack {
                Text(options.first(where: { $0.1 == selection })?.0 ?? title).lineLimit(1)
                Spacer(minLength: 10)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.muted)
            }.font(.control).padding(.horizontal, 13).frame(height: ControlMetrics.height)
                .background(FieldSurface(focused: expanded, hovering: hovering))
                .contentShape(RoundedRectangle(cornerRadius: PageMetrics.controlRadius, style: .continuous))
                .animation(reduceMotion ? nil : Motion.snappy, value: expanded)
                .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        }.buttonStyle(.plain).onHover { hovering = $0 }
            .modifier(FocusHalo(kind: .rounded(PageMetrics.controlRadius)))
            .accessibilityLabel(title).accessibilityValue(options.first(where: { $0.1 == selection })?.0 ?? "")
            .accessibilityAddTraits(.isButton)
            .popover(isPresented: $expanded, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(options.indices, id: \.self) { index in
                        SelectOption(title: options[index].0, selected: options[index].1 == selection) {
                            selection = options[index].1
                            expanded = false
                        }
                    }
                }.padding(8).background(Palette.surface).foregroundStyle(Palette.ink).environment(\.colorScheme, .dark)
            }
    }
}

private struct SelectOption: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if selected { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
            }.font(.switzer(size: 12, weight: selected ? .semibold : .regular)).padding(.horizontal, 10).padding(.vertical, 8).frame(minWidth: 190)
                .foregroundStyle(Palette.ink)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Palette.selection : (hovering ? Palette.hover : .clear)))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovering = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Wraps items onto new lines, keeping consistent spacing between items and rows.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1] = (last.indices + [index], last.width + spacing + size.width, max(last.height, size.height))
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}

/// Expandable section whose whole header row is clickable. macOS's DisclosureGroup only responds to its small triangle.
struct Disclosure<Content: View>: View {
    let title: String
    private let external: Binding<Bool>?
    private let content: () -> Content
    @State private var expandedLocally = false
    @State private var hovering = false
    @State private var pushedCursor = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, isExpanded: Binding<Bool>? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.external = isExpanded
        self.content = content
    }

    private var expanded: Bool { external?.wrappedValue ?? expandedLocally }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : Motion.snappy) {
                    if let external { external.wrappedValue.toggle() } else { expandedLocally.toggle() }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .frame(width: 16, height: 16)
                        .foregroundStyle(hovering || expanded ? AnyShapeStyle(Palette.ink) : AnyShapeStyle(Palette.muted))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text(title).foregroundStyle(hovering ? Palette.ink : Palette.muted)
                    Spacer(minLength: 0)
                }.padding(.vertical, 5).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                guard inside != hovering else { return }
                hovering = inside
                if inside && !pushedCursor {
                    NSCursor.pointingHand.push()
                    pushedCursor = true
                } else if !inside && pushedCursor {
                    NSCursor.pop()
                    pushedCursor = false
                }
            }
            .onDisappear {
                if pushedCursor {
                    NSCursor.pop()
                    pushedCursor = false
                }
                hovering = false
            }
            .modifier(FocusHalo(kind: .rounded(6)))
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityHint(expanded ? "Hides details" : "Shows details")
            if expanded {
                content().frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Sliding selection on a recessed track.
struct SegmentedTabs<Value: Hashable>: View {
    let options: [Value]
    let title: (Value) -> String
    @Binding var selection: Value
    @Namespace private var indicator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(options: [Value], title: KeyPath<Value, String>, selection: Binding<Value>) {
        self.options = options
        self.title = { $0[keyPath: title] }
        self._selection = selection
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                let thumbRadius = PageMetrics.controlRadius - 3
                Button {
                    withAnimation(reduceMotion ? nil : Motion.snappy) { selection = option }
                } label: {
                    Text(title(option)).font(.control)
                        .foregroundStyle(selected ? Palette.ink : Palette.muted)
                        .padding(.horizontal, 12).frame(height: ControlMetrics.height - 6)
                        .background {
                            if selected {
                                SegmentThumb().matchedGeometryEffect(id: "tab", in: indicator)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: thumbRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .modifier(FocusHalo(kind: .rounded(thumbRadius)))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(SegmentTrack())
        .fixedSize()
    }
}

/// The track behind segmented controls.
struct SegmentTrack: View {
    var radius: CGFloat? = nil
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius ?? PageMetrics.controlRadius, style: .continuous)
        shape.fill(Palette.well)
            .overlay(shape.strokeBorder(Palette.line, lineWidth: 1).allowsHitTesting(false))
    }
}

/// The selected segment, concentric inside `SegmentTrack`.
struct SegmentThumb: View {
    var radius: CGFloat? = nil
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius ?? (PageMetrics.controlRadius - 3), style: .continuous)
        shape.fill(Palette.elevated)
            .overlay(shape.strokeBorder(Palette.lineStrong, lineWidth: 1).allowsHitTesting(false))
    }
}
