import SwiftUI

// MARK: - Page structure
//
// Every list or detail screen is built from the same few pieces, so all features read as one app:
//
//   PageContainer            the scrolling column: same width, margins, and rhythm everywhere
//     BackLink               on detail pages, the way back to the section's face
//     PageHeading            title, one line of context, and the page's actions
//     PageToolbar            search, filters, sort: one row, no card around it
//     SectionHeader + ListCard   grouped rows, each row built with `listRow`
//     StatsCard              a handful of key figures side by side
//     Card                   free-form content that isn't a list
//     Footnote               the fine print, kept quiet at the bottom

enum PageMetrics {
    static let maxWidth: CGFloat = 960
    static let windowRadius: CGFloat = 18
    static let windowInset: CGFloat = 10
    static let horizontal: CGFloat = 32
    static let top: CGFloat = 28
    static let sectionSpacing: CGFloat = 22
    static let sectionHeaderSpacing: CGFloat = 10
    static let rowHorizontal: CGFloat = 18
    static let rowVertical: CGFloat = 13
    static let cardRadius: CGFloat = 16
    static let cardPadding: CGFloat = 20
    static let noticeRadius: CGFloat = 12
    static let controlRadius: CGFloat = 10
    static let sheetPadding: CGFloat = 28
}

/// The scrolling column every list and detail page sits in.
struct PageContainer<Content: View>: View {
    var spacing: CGFloat = PageMetrics.sectionSpacing
    var top: CGFloat = PageMetrics.top
    @ViewBuilder var content: Content
    @Environment(\.flatLayout) private var flatLayout

    var body: some View {
        if flatLayout {
            // Anchor long fixtures to the top so snapshots include the toolbar.
            GeometryReader { proxy in
                column.frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
            }
        } else {
            ScrollView {
                column.background(NoElasticScroll())
            }
            .scrollIndicators(.automatic)
        }
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(.horizontal, PageMetrics.horizontal)
            .padding(.top, top)
            .padding(.bottom, 28)
            .frame(maxWidth: PageMetrics.maxWidth + PageMetrics.horizontal * 2, alignment: .leading)
            .frame(maxWidth: .infinity, maxHeight: flatLayout ? .infinity : nil, alignment: .top)
    }
}

/// "‹ Cleanup": returns from a detail page to the section's face.
struct BackLink: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "arrow.left")
        }
        .buttonStyle(ViperButtonStyle(.secondary, compact: true))
        .keyboardShortcut("[", modifiers: .command)
        .accessibilityLabel("Back to \(title)")
        .accessibilityIdentifier("page.back")
    }
}

/// One row of controls above a list: search on the left, filters and sorting after it. Never boxed.
struct PageToolbar<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        HStack(spacing: 10) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The label above a group: a title, an optional count or total, and optional trailing actions.
struct SectionHeader<Trailing: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: ControlMetrics.spacing) {
            Text(title).font(.cardTitle).tracking(-0.2).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail).font(.captionText).monospacedDigit().foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 8)
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil) { self.init(title, detail: detail) { EmptyView() } }
}

/// A grouped list: one surface, rows separated by hairlines. Build each row with `.listRow()`.
struct ListCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PageMetrics.cardRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { content }
            // Every row draws a hairline above itself; shifting up by one point hides the first one under the clip.
            .padding(.top, -1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TileSurface(radius: PageMetrics.cardRadius))
            .clipShape(shape)
    }
}

/// A group header and its list, the most common block on a page.
struct ListSection<Trailing: View, Content: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PageMetrics.sectionHeaderSpacing) {
            SectionHeader(title, detail: detail) { trailing }
            ListCard { content }
        }
    }
}

extension ListSection where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, detail: detail, trailing: { EmptyView() }, content: content)
    }
}

extension View {
    /// Standard row chrome inside a `ListCard`: consistent padding, a hairline above, and a hover wash.
    func listRow(hovering: Bool = false, selected: Bool = false, inset: CGFloat = PageMetrics.rowHorizontal) -> some View {
        self
            .padding(.horizontal, PageMetrics.rowHorizontal)
            .padding(.vertical, PageMetrics.rowVertical)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Palette.selection : (hovering ? Palette.hover : .clear))
            .overlay(alignment: .top) {
                Rectangle().fill(Palette.line).frame(height: 1)
                    .padding(.horizontal, PageMetrics.rowHorizontal)
            }
            .contentShape(Rectangle())
    }
}

/// A row's leading symbol: a rounded-square badge with subtle tinted background.
struct RowGlyph: View {
    let symbol: String
    var size: CGFloat = 30
    var tint: Color?
    var body: some View {
        let color = tint ?? Palette.ink
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .medium))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(tint == nil ? 0.065 : 0.12), in: shape)
            .overlay(shape.strokeBorder(color.opacity(tint == nil ? 0.08 : 0.20), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// Title over a muted subtitle, the text block of every row.
struct RowText: View {
    let title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.rowTitle).foregroundStyle(Palette.ink).lineLimit(1)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle).font(.captionText).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.middle)
            }
        }
    }
}

/// A right-aligned figure in a row: tabular digits, medium weight.
struct RowValue: View {
    let text: String
    var muted = false
    var body: some View {
        Text(text).font(.control).monospacedDigit()
            .foregroundStyle(muted ? Palette.muted : Palette.ink).lineLimit(1)
    }
}

/// The trailing chevron on rows that open something.
struct RowChevron: View {
    var lit = false
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
            .foregroundStyle(lit ? Palette.ink : Palette.faint)
            .accessibilityHidden(true)
    }
}

/// A few key figures side by side in one surface, split by hairlines.
struct StatsCard: View {
    struct Stat: Identifiable {
        let label: String
        let value: String
        var caption: String?
        var tint: Color?
        var id: String { label }
    }
    let stats: [Stat]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.element.id) { index, stat in
                if index > 0 { Rectangle().fill(Palette.line).frame(width: 1).padding(.vertical, 14) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if let tint = stat.tint { Circle().fill(tint).frame(width: 6, height: 6) }
                        Text(stat.label).font(.captionText).foregroundStyle(Palette.muted)
                    }
                    Text(stat.value).font(.switzer(size: 27, weight: .medium)).tracking(-0.8).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                    if let caption = stat.caption {
                        Text(caption).font(.smallText).foregroundStyle(Palette.faint).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.vertical, 20)
                .accessibilityElement(children: .combine)
            }
        }
        .background(TileSurface(radius: PageMetrics.cardRadius))
    }
}

/// Fine print at the bottom of a page or section.
struct Footnote: View {
    let text: String
    var body: some View {
        Text(text).font(.captionText).foregroundStyle(Palette.muted).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}

/// A compact options menu for secondary filters (show system apps, include dependencies), so the toolbar stays one row.
struct OptionsMenu<Content: View>: View {
    var title = "Options"
    @ViewBuilder var content: Content
    @Environment(\.flatLayout) private var flatLayout
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if flatLayout {
                label
            } else {
                Menu { content } label: { label }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
            }
        }
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .modifier(FocusHalo(kind: .rounded(PageMetrics.controlRadius)))
    }

    private var label: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.muted)
            Text(title)
        }
        .font(.control)
        .foregroundStyle(Palette.ink)
        .padding(.horizontal, 13)
        .frame(height: ControlMetrics.height)
        .background(FieldSurface(hovering: hovering))
        .contentShape(RoundedRectangle(cornerRadius: PageMetrics.controlRadius, style: .continuous))
    }
}

/// Turns off elastic overscroll so the column never drags away from the window's edge.
struct NoElasticScroll: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            var node = view.superview
            while let current = node {
                if let scrollView = current as? NSScrollView {
                    scrollView.verticalScrollElasticity = .none
                    scrollView.horizontalScrollElasticity = .none
                    break
                }
                node = current.superview
            }
        }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
