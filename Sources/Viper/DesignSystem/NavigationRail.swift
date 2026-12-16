import SwiftUI

extension Page {
    var displayName: String {
        switch self {
        case .overview: "Smart Care"
        case .leftovers: "Cleanup"
        case .memory: "Speed"
        case .system: "Health"
        case .storage: "Files"
        case .discover: "Get apps"
        default: rawValue
        }
    }

    var navigationSymbol: String {
        switch self {
        case .overview: "sparkles"
        case .leftovers: "trash"
        case .memory: "gauge.with.dots.needle.67percent"
        case .storage: "folder"
        case .system: "heart.text.square"
        case .privacy: "lock.shield"
        case .uninstaller: "square.grid.2x2"
        default: icon
        }
    }
}

struct NavigationRail: View {
    @EnvironmentObject private var model: AppModel
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                ViperMark().frame(width: 22, height: 22)
                Text("Viper").font(.switzer(size: 20, weight: .semibold)).tracking(-0.6)
                Spacer(minLength: 0)
                if !model.pinnedQuickTools.isEmpty {
                    Menu {
                        ForEach(model.pinnedQuickTools) { tool in
                            Button(tool.title) { model.performQuickTool(tool) }
                                .disabled(model.quickToolUnavailableReason(tool) != nil)
                        }
                    } label: {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.blue)
                            .frame(width: 28, height: 28)
                            .background(Palette.selection, in: Circle())
                            .overlay(Circle().strokeBorder(Palette.blue.opacity(0.24), lineWidth: 1))
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Pinned tools").accessibilityLabel("Pinned tools")
                    .accessibilityIdentifier("quickTools.favorites")
                }
            }
            .padding(.horizontal, 10)
            // Keep clear of the macOS window traffic lights (y = 9...23, titlebar = 32).
            .padding(.top, 48)
            Spacer().frame(minHeight: 18, maxHeight: 28)
            links("My Mac", pages: [.overview, .leftovers, .memory, .storage, .privacy, .system])
            Spacer().frame(minHeight: 16, maxHeight: 24)
            links("Applications", pages: [.uninstaller, .updates, .discover])
            Spacer(minLength: 12)
            if let activity = model.activityLabel {
                HStack(spacing: 9) {
                    ScanPulse()
                    Text(activity.capitalized).font(.captionText).lineLimit(1).minimumScaleFactor(0.8)
                }
                .foregroundStyle(Palette.blue)
                .padding(.horizontal, 10).padding(.bottom, 10)
            }
            GlowDivider().padding(.horizontal, 10).padding(.bottom, 10)
            VStack(alignment: .leading, spacing: 2) {
                RailButton(title: "Quick tools", symbol: "magnifyingglass", highlight: highlight, shortcut: "⌘K") {
                    model.openQuickTools()
                }
                .accessibilityIdentifier("quickTools.open")
                .help("Quick tools (⌘K)")
                destination(.settings)
            }
        }
        .padding(.horizontal, 12).padding(.bottom, 14)
        .frame(width: 212)
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : Motion.snappy, value: model.page)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigation")
    }

    private func links(_ label: String, pages: [Page]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.smallLabel).foregroundStyle(Palette.faint)
                .padding(.leading, 10).padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
            ForEach(pages) { page in destination(page) }
        }
    }

    private func destination(_ page: Page) -> some View {
        RailButton(title: page.displayName, symbol: page.navigationSymbol, highlight: highlight,
                   selected: model.page == page, count: page == .updates ? model.openUpdateCount : 0) {
            if model.page == page { model.setDetails(page, expanded: false) }
            model.page = page
        }
        .accessibilityIdentifier("navigation.\(page.rawValue)")
    }
}

private struct RailButton: View {
    let title: String
    let symbol: String
    let highlight: Namespace.ID
    var selected = false
    var count = 0
    var shortcut: String?
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PageMetrics.controlRadius, style: .continuous)
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14.5, weight: .medium))
                    .frame(width: 18)
                    .foregroundStyle(selected ? Palette.blue : hovering ? Palette.ink : Palette.muted)
                Text(title).font(.switzer(size: 13.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1).minimumScaleFactor(0.9).layoutPriority(1)
                Spacer(minLength: 0)
                if count > 0 {
                    Text(count.formatted()).font(.smallLabel.monospacedDigit()).foregroundStyle(Palette.blue)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Palette.selection, in: Capsule())
                } else if let shortcut {
                    Text(shortcut).font(.smallLabel).fixedSize().foregroundStyle(Palette.faint)
                }
            }
            .foregroundStyle(selected || hovering ? Palette.ink : Palette.muted)
            .padding(.horizontal, 10).frame(height: 36)
            .background {
                if selected {
                    shape.fill(Palette.selection)
                        .overlay(shape.strokeBorder(Palette.blue.opacity(0.22), lineWidth: 1))
                        .matchedGeometryEffect(id: "destination", in: highlight)
                } else if hovering {
                    shape.fill(Palette.hover)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .modifier(FocusHalo(kind: .rounded(PageMetrics.controlRadius)))
        .accessibilityLabel(title)
        .accessibilityValue(count > 0 ? "\(count) available" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Folded, tapered strokes keep the mark readable at sidebar and menu sizes.
struct ViperMark: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            var left = Path()
            left.addLines([.init(x: 0, y: 8), .init(x: 29, y: 8), .init(x: 61, y: 69),
                           .init(x: 50, y: 95), .init(x: 42, y: 88)])
            left.closeSubpath()
            context.fill(left, with: .linearGradient(Gradient(colors: [.white, Color(hex: 0x8495AE)]),
                                                     startPoint: .zero, endPoint: .init(x: 55, y: 90)))
            var right = Path()
            right.addLines([.init(x: 70, y: 8), .init(x: 100, y: 8), .init(x: 53, y: 93)])
            right.addQuadCurve(to: .init(x: 42, y: 88), control: .init(x: 48, y: 102))
            right.addLine(to: .init(x: 36, y: 76))
            right.closeSubpath()
            context.fill(right, with: .color(.white))
        }
        .accessibilityHidden(true)
    }
}
