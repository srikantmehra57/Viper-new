import SwiftUI

struct SecondaryAction: View {
    let title: String
    var icon: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if let icon { Label(title, systemImage: icon) }
            else { Text(title) }
        }
        .buttonStyle(ViperButtonStyle(.secondary, compact: true))
    }
}

struct HeroTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(spacing: 10) {
            Text(title).font(.display).tracking(-1.1)
                .foregroundStyle(Palette.titleGradient)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.78)
                .contentTransition(.numericText())
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle).font(.switzer(size: 14)).foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center).lineSpacing(3)
                    .frame(maxWidth: 410).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One large number, its fraction and unit dimmed — "1" bright, ".4 GB" grey — with a caption beneath.
struct BigFigure: View {
    let value: String
    var caption: String?
    var size: CGFloat = 48

    var body: some View {
        let split = Self.split(value)
        VStack(spacing: 6) {
            (Text(split.lead).foregroundStyle(Palette.ink) + Text(split.rest).foregroundStyle(Palette.faint))
                .font(.switzer(size: size, weight: .medium)).tracking(-1.6)
                .lineLimit(1).minimumScaleFactor(0.6)
                .contentTransition(.numericText())
            if let caption {
                Text(caption).font(.copy).foregroundStyle(Palette.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Splits "1.4 GB" into ("1", ".4 GB") and "12 apps" into ("12", " apps"). Text without a leading number stays whole.
    static func split(_ value: String) -> (lead: String, rest: String) {
        guard let first = value.first, first.isNumber else { return (value, "") }
        let lead = value.prefix { $0.isNumber || $0 == "," }
        return (String(lead), String(value.dropFirst(lead.count)))
    }
}

struct FeatureBullet: Identifiable {
    let icon: String
    let title: String
    let detail: String
    var id: String { title }
}

/// A short, horizontal preview of the three things a check covers.
struct FeatureBullets: View {
    let bullets: [FeatureBullet]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(bullets) { bullet in
                VStack(spacing: 7) {
                    Image(systemName: bullet.icon).font(.system(size: 17)).foregroundStyle(Palette.blue)
                        .frame(height: 24).padding(.bottom, 3)
                    Text(bullet.title).font(.rowTitle)
                    Text(bullet.detail).font(.captionText).foregroundStyle(Palette.muted)
                        .lineSpacing(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: 590)
        .padding(.vertical, 8)
    }
}

struct InfoCard<Content: View>: View {
    var width: CGFloat? = 536
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, 20).padding(.vertical, 5)
            .frame(maxWidth: width ?? .infinity)
            .background(TileSurface())
    }
}

struct InfoCardDivider: View {
    var body: some View { GlowDivider() }
}

struct ResultTile: View {
    let icon: String
    let title: String
    let value: String
    let caption: String
    var included: Binding<Bool>?
    var reviewTitle = "Review"
    let review: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            if let included {
                Toggle(isOn: included) { EmptyView() }
                    .toggleStyle(.checkbox).frame(width: 24, height: 24)
                    .accessibilityLabel("Include \(title) in Run")
            } else {
                Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Palette.muted)
                    .frame(width: 24)
            }
            Button(action: review) {
                HStack(spacing: 12) {
                    RowText(title: title, subtitle: caption)
                    Spacer(minLength: 4)
                    RowValue(text: value, muted: included?.wrappedValue == false)
                    RowChevron()
                }
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(reviewTitle) · \(title)")
            .accessibilityLabel("\(reviewTitle) \(title), \(value). \(caption)")
        }
        .accessibilityElement(children: .contain)
    }
}

struct CheckProgressRow: View {
    let title: String
    let icon: String
    let state: State
    enum State: String { case waiting = "Waiting", running = "Checking", done = "Done", problem = "Incomplete" }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 15)).frame(width: 20)
                .foregroundStyle(state == .running ? Palette.blue : Palette.muted)
            Text(title).font(.rowTitle)
                .foregroundStyle(state == .waiting ? Palette.faint : Palette.ink)
            Spacer()
            switch state {
            case .waiting: Image(systemName: "ellipsis").foregroundStyle(Palette.faint)
            case .running: ScanPulse()
            case .done: Image(systemName: "checkmark").foregroundStyle(Palette.mint)
            case .problem: Image(systemName: "exclamationmark.circle").foregroundStyle(Palette.yellow)
            }
        }
        .frame(height: 46)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title).accessibilityValue(state.rawValue)
    }
}

/// A flat variant lets the offscreen renderer inspect full scrolling pages.
private struct FlatLayoutKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var flatLayout: Bool {
        get { self[FlatLayoutKey.self] }
        set { self[FlatLayoutKey.self] = newValue }
    }
}

struct SectionPage<Hero: View, Details: View>: View {
    let page: Page
    @ViewBuilder var hero: Hero
    @ViewBuilder var details: Details
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.flatLayout) private var flatLayout
    @State private var lift: CGFloat = 0
    @State private var activity = false

    private var expanded: Bool { model.expandedDetails.contains(page) }

    private var showDetails: Bool {
        switch page {
        case .storage: model.scan == nil
        case .memory: model.memory.report == nil
        case .leftovers: model.junk.report == nil && model.leftovers.report == nil
        case .updates: model.updateReport == nil || model.checkingUpdates
        case .system: model.systemState.snapshot == nil
        default: false
        }
    }

    var body: some View {
        Group {
            if expanded {
                PageContainer {
                    BackLink(title: page.displayName) { model.setDetails(page, expanded: false) }
                        .padding(.bottom, -ControlMetrics.spacing)
                    details
                }
            } else {
                VStack(spacing: 0) {
                    PageHeading(page.displayName) {
                        if page == .overview {
                            if model.macScan.isRunning {
                                SecondaryAction(title: "Scan details", icon: "list.bullet") { model.setDetails(page, expanded: true) }
                            }
                            SecondaryAction(title: "Activity", icon: "clock.arrow.circlepath") { activity = true }
                        } else if showDetails {
                            SecondaryAction(title: "Details", icon: "list.bullet") { model.setDetails(page, expanded: true) }
                        }
                    }
                    .padding(.horizontal, PageMetrics.horizontal)
                    .padding(.top, PageMetrics.top)
                    .frame(maxWidth: PageMetrics.maxWidth + PageMetrics.horizontal * 2)
                    if flatLayout {
                        stage.frame(maxHeight: .infinity)
                    } else {
                        GeometryReader { proxy in
                            ScrollView {
                                stage.frame(minHeight: proxy.size.height)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        }
                    }
                }
                .background(alignment: .bottom) {
                    LiftLight(strength: 0.28 + 0.42 * lift)
                        .frame(height: 320 + 260 * lift)
                        .animation(reduceMotion ? nil : Motion.snappy, value: lift)
                }
                .onPreferenceChange(LiftPreference.self) { lift = $0 }
            }
        }
        .animation(reduceMotion ? nil : Motion.snappy, value: expanded)
        .sheet(isPresented: $activity) {
            VStack(alignment: .trailing, spacing: 20) {
                ActivitySection()
                Button("Done") { activity = false }
                    .buttonStyle(ViperButtonStyle()).keyboardShortcut(.cancelAction)
            }
            .padding(PageMetrics.sheetPadding).frame(width: 760)
            .background(SheetBackground()).foregroundStyle(Palette.ink).environment(\.colorScheme, .dark)
        }
    }

    private var stage: some View {
        hero
            .padding(.horizontal, PageMetrics.horizontal)
            .padding(.bottom, 28)
            .frame(maxWidth: PageMetrics.maxWidth + PageMetrics.horizontal * 2)
            .frame(maxWidth: .infinity)
    }
}

struct HeroStack<Middle: View, Links: View>: View {
    let section: Page
    var symbol: String? = nil
    var active = false
    var progress: Double? = nil
    let title: String
    var subtitle: String? = nil
    var button: AnyView? = nil
    @ViewBuilder var middle: Middle
    @ViewBuilder var links: Links

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 6)
            StatusDisc(symbol: symbol ?? section.navigationSymbol, active: active, progress: progress)
                .padding(.bottom, 21)
            HeroTitle(title: title, subtitle: subtitle).padding(.bottom, 26)
            middle
            if let button {
                Spacer(minLength: 22).frame(maxHeight: 44)
                button
            }
            if Links.self != EmptyView.self {
                HStack(spacing: 10) { links }.padding(.top, 15)
            }
            Spacer(minLength: 8)
        }
        .background { Color.clear.preference(key: LiftPreference.self, value: active || progress != nil ? 0.75 : 0) }
    }
}

struct StatusDisc: View {
    let symbol: String
    var active = false
    var progress: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if symbol == "checkmark", !active {
                CompletionBadge(symbol: symbol, diameter: 68)
            } else {
                Circle().fill(Palette.surface)
                    .overlay(Circle().strokeBorder(Palette.lineStrong, lineWidth: 1))
                Image(systemName: symbol).font(.system(size: 28, weight: .medium))
                    .foregroundStyle(Palette.ink)
                if let progress {
                    Circle().trim(from: 0, to: min(1, max(0, progress)))
                        .stroke(Palette.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90)).padding(-6)
                        .shadow(color: Palette.beam, radius: 6)
                        .animation(reduceMotion ? nil : Motion.snappy, value: progress)
                } else if active {
                    ScanPulse(size: 84)
                }
            }
        }
        .frame(width: 74, height: 74)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 22)))
        .accessibilityHidden(true)
    }
}

extension AppModel {
    func setDetails(_ page: Page, expanded: Bool) {
        if expanded { expandedDetails.insert(page) } else { expandedDetails.remove(page) }
    }

    func toggleDetails(_ page: Page) { setDetails(page, expanded: !expandedDetails.contains(page)) }

    /// Opens a section with its details already showing, e.g. from a Smart Care tile.
    func reveal(_ page: Page) {
        expandedDetails.insert(page)
        self.page = page
    }
}

// MARK: - Consent

/// Asked once, the first time someone presses a button that changes something.
struct ChangeConsentSheet: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HairlineGlyph(symbol: "checkmark.shield", size: 52).padding(.top, 6).padding(.bottom, 18)
            Text("Allow reviewed changes?").font(.sheetTitle).tracking(-0.4)
            Text("You can turn this off in Settings at any time.").font(.switzer(size: 12.5)).foregroundStyle(Palette.muted)
                .padding(.top, 6).padding(.bottom, 22)
            InfoCard(width: nil) {
                promise("arrow.uturn.backward", "Viper moves selected cleanup files to the Trash. You can restore them until you empty it.")
                InfoCardDivider()
                promise("lock", "Package updates and installs can change dependencies. Viper can’t undo those changes.")
                InfoCardDivider()
                promise("hand.raised", "Memory cleanup asks the selected apps to quit. Save your work first.")
            }
            HStack(spacing: 10) {
                Button("Not now") { model.resolveChangeConsent(allowed: false) }
                    .buttonStyle(ViperButtonStyle(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button("Allow and continue") { model.resolveChangeConsent(allowed: true) }
                    .buttonStyle(ViperButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("consent.allow")
            }
            .padding(.top, 24)
        }
        .padding(PageMetrics.sheetPadding)
        .frame(width: 480)
        .background(SheetBackground())
        .foregroundStyle(Palette.ink)
        .environment(\.colorScheme, .dark)
    }

    private func promise(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(Palette.muted).frame(width: 18)
            Text(text).font(.switzer(size: 12.5)).foregroundStyle(Palette.ink.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 11)
    }
}

extension AppModel {
    /// Runs `action` now if changes are allowed, otherwise asks once and runs it on approval.
    func withChangeConsent(_ action: @escaping () -> Void) {
        if settings.allowReviewedChanges {
            action()
        } else {
            pendingConsentAction = action
            showingChangeConsent = true
        }
    }

    func resolveChangeConsent(allowed: Bool) {
        let action = pendingConsentAction
        pendingConsentAction = nil
        showingChangeConsent = false
        guard allowed else { return }
        settings.allowReviewedChanges = true
        action?()
    }
}
