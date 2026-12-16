import AppKit
import SwiftUI
import ViperCore

struct DiscoverView: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var category: CatalogCategory?
    @State private var statusFilter = StatusFilter.all
    @State private var detail: CatalogEntry?
    @State private var collection: StarterCollection?
    @AppStorage("viper.discover.layout") private var layout = CatalogLayout.grid

    enum StatusFilter: Hashable { case all, available, installed }
    enum CatalogLayout: String { case grid, list }

    var body: some View {
        DiscoverHeading(progress: model.scanProgress, heroDetail: model.catalog.map(heroDetail))
            .task { model.loadDiscover() }
            .sheet(item: $detail) { entry in CatalogDetailSheet(entry: entry).environmentObject(model) }
            .sheet(item: $collection) { item in
                CollectionSheet(collection: item) { entry in
                    // Let the collection sheet close before the app's own sheet opens.
                    collection = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { detail = entry }
                }.environmentObject(model)
            }
            .sheet(isPresented: Binding(get: { model.installReview != nil }, set: { if !$0 { model.cancelReview() } })) {
                InstallReviewSheet().environmentObject(model)
            }
            .sheet(item: Binding(get: { model.prerequisite }, set: { model.prerequisite = $0 })) { manager in
                PrerequisiteSheet(manager: manager).environmentObject(model)
            }
        InterruptedOperationsCard(kind: .install)
        if let catalog = model.catalog {
            setupNotice
            if !model.installQueue.isEmpty { InstallQueueCard() }
            if !model.installSelection.isEmpty { selectionBar(catalog) }
            filters
            if search.isEmpty && category == nil && statusFilter == .all {
                CollectionStrip(catalog: catalog) { collection = $0 }
            }
            results(catalog)
            if !model.installJournal.isEmpty { history }
        } else if let message = model.catalogMessage {
            EmptyPanel(icon: "exclamationmark.triangle", title: "The catalog couldn’t be loaded.", detail: message + " No software was installed.")
        }
    }

    private func heroDetail(_ catalog: Catalog) -> String {
        let checked: String
        if let refreshed = model.catalogMetadata.refreshedAt {
            checked = Date().timeIntervalSince(refreshed) > 86_400
                ? "availability checked \(RelativeDateTimeFormatter().localizedString(for: refreshed, relativeTo: Date())) — refresh for current versions"
                : "availability checked \(RelativeDateTimeFormatter().localizedString(for: refreshed, relativeTo: Date()))"
        } else {
            checked = "availability not checked yet"
        }
        return "\(catalog.apps.count) curated apps · \(checked)"
    }

    /// Only shown when something blocks installing. Details live in the setup sheet.
    @ViewBuilder private var setupNotice: some View {
        if let environment = model.installEnvironment {
            let missing = [environment.homebrew.isEmpty ? PackageManager.homebrew : nil, environment.npm.isEmpty ? PackageManager.npm : nil].compactMap { $0 }
            ForEach(missing, id: \.self) { manager in
                HStack(spacing: 12) {
                    Circle().fill(Palette.yellow).frame(width: 6, height: 6)
                    Text(manager == .homebrew ? "Homebrew isn’t set up, so most apps here can’t install yet." : "npm isn’t set up, so command-line tools can’t install yet.")
                        .font(.copy)
                    Spacer()
                    Button("How to set up") { model.prerequisite = manager }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .noticeBackground(Palette.yellow)
            }
            if environment.checks.contains(where: { !$0.succeeded }) && missing.isEmpty {
                NoticeLine(text: environment.checks.filter { !$0.succeeded }.map { "\($0.name): \($0.detail)" }.joined(separator: " "))
            }
        }
    }

    /// One row: search, category, status, layout.
    private var filters: some View {
        PageToolbar {
            SearchField(placeholder: "Search apps or publishers", text: $search).frame(maxWidth: 300)
            ViperSelect(title: "Category", selection: $category,
                        options: [("All categories", Optional<CatalogCategory>.none)] + CatalogCategory.allCases.map { ($0.title, Optional($0)) })
                .frame(width: 170)
            ViperSelect(title: "Status", selection: $statusFilter, options: [("All apps", .all), ("Not installed", .available), ("Installed", .installed)])
                .frame(width: 140)
            Spacer(minLength: 8)
            LayoutToggle(layout: $layout)
        }
    }

    private func selectionBar(_ catalog: Catalog) -> some View {
        HStack(spacing: 14) {
            HStack(spacing: -10) {
                ForEach(model.installSelection.prefix(5).compactMap(catalog.entry)) { entry in CatalogIcon(entry: entry, appURL: nil, size: 30) }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("\(model.installSelection.count) selected").font(.switzer(size: 15, weight: .semibold))
                    .contentTransition(.numericText()).animation(Motion.snappy, value: model.installSelection.count)
                Text(model.installSelection.compactMap { catalog.entry($0)?.name }.joined(separator: ", ")).font(.captionText).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer()
            Button("Clear") { model.installSelection.removeAll() }.buttonStyle(ViperButtonStyle(.secondary))
            Button { model.reviewInstall() } label: { Label("Review and install", systemImage: "arrow.down") }
                .buttonStyle(ViperButtonStyle()).disabled(model.installReview != nil || model.installing || model.checkingUpdates || model.refreshingCatalog || model.detectingInstalls)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(TileSurface(highlighted: true, radius: PageMetrics.cardRadius))
    }

    private func results(_ catalog: Catalog) -> some View {
        let entries = catalog.apps.filter { entry in
            let status = model.status(for: entry)
            let matchesSearch = search.isEmpty || [entry.name, entry.publisher, entry.summary, entry.install.package ?? ""].contains { $0.localizedCaseInsensitiveContains(search) }
            let matchesStatus: Bool
            switch statusFilter {
            case .all: matchesStatus = true
            case .installed: matchesStatus = status?.isInstalled == true
            case .available:
                switch status {
                case .available?, .external?: matchesStatus = true
                default: matchesStatus = false
                }
            }
            return matchesSearch && matchesStatus && (category == nil || entry.category == category)
        }
        return VStack(alignment: .leading, spacing: PageMetrics.sectionHeaderSpacing) {
            SectionHeader(category?.title ?? "All apps", detail: "\(entries.count)")
            if entries.isEmpty {
                EmptyPanel(icon: "magnifyingglass", title: "No matching apps", detail: "Try a different name or clear a filter.")
            } else if layout == .grid {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12)], spacing: 12) {
                    ForEach(entries) { entry in CatalogCard(entry: entry) { detail = entry } }
                }
            } else {
                ListCard {
                    LazyVStack(spacing: 0) {
                        ForEach(entries) { entry in
                            CatalogRow(entry: entry) { detail = entry }
                        }
                    }
                }
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            Disclosure("Install history") {
                ListCard {
                    ForEach(model.installJournal.suffix(20).reversed()) { item in
                        HStack(spacing: 12) {
                            RowText(title: "\(item.appName) · \(item.outcome)\(item.version.map { " · \($0)" } ?? "")",
                                    subtitle: "\(item.source) “\(item.package)”")
                            Spacer()
                            Text(item.date.formatted(date: .abbreviated, time: .shortened)).font(.captionText).foregroundStyle(Palette.muted)
                        }
                        .listRow()
                    }
                }.padding(.top, 8)
            }.font(.captionText)
            Footnote(text: "The history records outcomes only. Viper can’t roll back installs; use the Uninstaller or the package manager to remove software.")
        }
    }
}

private struct DiscoverHeading: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var progress: ScanProgressModel
    let heroDetail: String?

    private var checking: Bool { model.refreshingCatalog || model.detectingInstalls }

    var body: some View {
        PageHeading("Get apps",
                    subtitle: checking
                        ? (model.refreshingCatalog ? progress.catalog : "Checking installed apps, Homebrew, and npm…")
                        : heroDetail) {
            if checking {
                ScanPulse()
                Button("Cancel check") { model.cancelCatalogRefresh() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
            } else {
                Button { model.refreshDiscover() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .disabled(model.catalog == nil || model.installing || model.checkingUpdates || model.reviewTask != nil)
                    .help("Checks what’s installed, then asks Homebrew and npm for current versions. Never installs anything.")
            }
        }
    }
}

private struct LayoutToggle: View {
    @Binding var layout: DiscoverView.CatalogLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 2) {
            option(.grid, icon: "square.grid.2x2", label: "Grid")
            option(.list, icon: "list.bullet", label: "List")
        }
        .padding(3)
        .fixedSize()
        .background(SegmentTrack())
    }
    @Namespace private var indicator
    private func option(_ value: DiscoverView.CatalogLayout, icon: String, label: String) -> some View {
        let thumbRadius = PageMetrics.controlRadius - 3
        return Button { withAnimation(reduceMotion ? nil : Motion.snappy) { layout = value } } label: {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).frame(width: 34, height: ControlMetrics.height - 6)
                .foregroundStyle(layout == value ? Palette.ink : Palette.muted)
                .background {
                    if layout == value {
                        SegmentThumb().matchedGeometryEffect(id: "layout", in: indicator)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: thumbRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .modifier(FocusHalo(kind: .rounded(thumbRadius)))
        .help("\(label) view").accessibilityLabel("\(label) view").accessibilityAddTraits(layout == value ? .isSelected : [])
    }
}

// MARK: - Collections

/// Starter collections as slim tiles, all visible at once: icons, name, and one Add action.
private struct CollectionStrip: View {
    let catalog: Catalog
    let open: (StarterCollection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PageMetrics.sectionHeaderSpacing) {
            SectionHeader("Starter collections", detail: "Add a whole set in one step")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12)], spacing: 12) {
                ForEach(catalog.collections) { collection in
                    CollectionTile(collection: collection, catalog: catalog) { open(collection) }
                }
            }
        }
    }

}

private struct CollectionTile: View {
    @EnvironmentObject private var model: AppModel
    let collection: StarterCollection
    let catalog: Catalog
    let open: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let entries = collection.apps.compactMap(catalog.entry)
        let addable = entries.filter { !model.installSelection.contains($0.id) && model.status(for: $0)?.isSelectable == true }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: -6) {
                    ForEach(entries.prefix(3)) { entry in
                        CatalogIcon(entry: entry, appURL: model.installedAppURL(for: entry), size: 32)
                    }
                }.accessibilityHidden(true)
                Spacer()
                if !addable.isEmpty {
                    Button { model.addCollection(collection) } label: {
                        Label("Add \(addable.count)", systemImage: "plus")
                    }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .accessibilityLabel("Add \(addable.count) apps from \(collection.name)")
                } else {
                    let selected = entries.filter { model.installSelection.contains($0.id) }.count
                    if selected > 0 {
                        Label("\(selected) selected", systemImage: "checkmark")
                            .font(.captionText).foregroundStyle(Palette.blue)
                    }
                }
            }
            Button(action: open) {
                HStack(spacing: 6) {
                    Text(collection.name).font(.rowTitle).lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(entries.count) apps").font(.captionText).foregroundStyle(Palette.muted)
                    RowChevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(TileSurface(highlighted: hovering, radius: PageMetrics.cardRadius)
            .contentShape(Rectangle()).onTapGesture(perform: open))
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Show apps in \(collection.name)", open)
    }
}

/// What's in a collection: every app with its status, added one by one or all together.
private struct CollectionSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let collection: StarterCollection
    let openApp: (CatalogEntry) -> Void

    var body: some View {
        let entries = collection.apps.compactMap { model.catalog?.entry($0) }
        let addable = entries.filter { !model.installSelection.contains($0.id) && model.status(for: $0)?.isSelectable == true }
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(collection.name).font(.sheetTitle).tracking(-0.5)
                Text(collection.summary).font(.copy).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                ListCard {
                    LazyVStack(spacing: 0) {
                        ForEach(entries) { entry in CollectionAppRow(entry: entry) { openApp(entry) } }
                    }
                }
            }
            .frame(maxHeight: 420)
            HStack {
                Button("Done") { dismiss() }.buttonStyle(ViperButtonStyle(.secondary)).keyboardShortcut(.cancelAction)
                Spacer()
                if !addable.isEmpty {
                    Button { model.addCollection(collection); dismiss() } label: {
                        Label("Add \(addable.count) to selection", systemImage: "plus")
                    }
                    .buttonStyle(ViperButtonStyle()).keyboardShortcut(.defaultAction)
                }
            }
        }.padding(PageMetrics.sheetPadding).frame(width: 600).background(SheetBackground()).foregroundStyle(Palette.ink).environment(\.colorScheme, .dark)
    }
}

private struct CollectionAppRow: View {
    @EnvironmentObject private var model: AppModel
    let entry: CatalogEntry
    let showDetails: () -> Void
    @State private var hovering = false

    var body: some View {
        let status = model.status(for: entry)
        HStack(spacing: 12) {
            CatalogIcon(entry: entry, appURL: model.installedAppURL(for: entry), size: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.name).font(.switzer(size: 13, weight: .semibold)).lineLimit(1)
                    Text(entry.publisher).font(.smallText).foregroundStyle(Palette.muted).lineLimit(1)
                }
                Text(entry.summary).font(.smallText).foregroundStyle(Palette.muted).lineLimit(1)
            }
            Spacer(minLength: 8)
            StatusBadge(entry: entry, status: status, queued: model.queueItem(for: entry)?.state, progress: model.queueItem(for: entry)?.progress, stale: model.catalogAvailabilityIsStale(entry))
            CatalogPrimaryAction(entry: entry, status: status, selected: model.installSelection.contains(entry.id), compact: true, showDetails: showDetails)
        }
        .listRow(hovering: hovering, inset: 62)
        .onTapGesture(perform: showDetails)
        .onHover { hovering = $0 }
        .help("Show details for \(entry.name)")
    }
}

// MARK: - Cards and rows

private struct CatalogCard: View {
    @EnvironmentObject private var model: AppModel
    let entry: CatalogEntry
    let showDetails: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let status = model.status(for: entry)
        let selected = model.installSelection.contains(entry.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                CatalogIcon(entry: entry, appURL: model.installedAppURL(for: entry), size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name).font(.switzer(size: 14, weight: .semibold)).lineLimit(1)
                    Text(entry.publisher).font(.captionText).foregroundStyle(Palette.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Palette.onAccent).frame(width: 20, height: 20)
                        .background(Circle().fill(Palette.blue))
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityLabel("Selected")
                }
            }
            Text(entry.summary).font(.captionText).foregroundStyle(Palette.muted).lineLimit(2, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .topLeading).padding(.top, 10)
            HStack(spacing: 8) {
                StatusBadge(entry: entry, status: status, queued: model.queueItem(for: entry)?.state, progress: model.queueItem(for: entry)?.progress, stale: model.catalogAvailabilityIsStale(entry))
                Spacer(minLength: 6)
                CatalogPrimaryAction(entry: entry, status: status, selected: selected, compact: true, showDetails: showDetails)
            }
            .frame(minHeight: 30).padding(.top, 14)
            if let item = model.queueItem(for: entry), item.state == .installing {
                ActivityBar(fraction: item.progress?.overallFraction ?? 0.04, height: 5)
                    .padding(.top, 12)
                    .transition(.opacity)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TileSurface(highlighted: selected || hovering, radius: PageMetrics.cardRadius))
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .animation(reduceMotion ? nil : Motion.snappy, value: selected)
        .contentShape(Rectangle())
        .onTapGesture(perform: showDetails)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: "Show details", showDetails)
    }
}

private struct CatalogRow: View {
    @EnvironmentObject private var model: AppModel
    let entry: CatalogEntry
    let showDetails: () -> Void
    @State private var hovering = false

    var body: some View {
        let status = model.status(for: entry)
        let selected = model.installSelection.contains(entry.id)
        HStack(spacing: 14) {
            CatalogIcon(entry: entry, appURL: model.installedAppURL(for: entry), size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.name).font(.rowTitle).lineLimit(1)
                    Text(entry.publisher).font(.captionText).foregroundStyle(Palette.muted).lineLimit(1)
                }
                Text(entry.summary).font(.captionText).foregroundStyle(Palette.muted).lineLimit(1).truncationMode(.tail)
            }.padding(.trailing, 16).frame(maxWidth: .infinity, alignment: .leading)
            StatusBadge(entry: entry, status: status, queued: model.queueItem(for: entry)?.state, progress: model.queueItem(for: entry)?.progress, stale: model.catalogAvailabilityIsStale(entry)).frame(width: 170, alignment: .trailing)
            CatalogPrimaryAction(entry: entry, status: status, selected: selected, compact: true, showDetails: showDetails).frame(width: 96, alignment: .trailing)
        }
        .listRow(hovering: hovering, selected: selected, inset: 60)
        .onTapGesture(perform: showDetails)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: "Show details", showDetails)
    }
}

/// Loads reviewed catalog icons shipped in the app bundle. There is no runtime download.
@MainActor private enum CatalogIconStore {
    struct Asset {
        let image: NSImage
        let isOpaqueSquare: Bool
    }
    private static var cache: [String: Asset] = [:]
    private static var missing = Set<String>()

    static func asset(_ id: String) -> Asset? {
        if let hit = cache[id] { return hit }
        guard !missing.contains(id) else { return nil }
        var url = Bundle.main.url(forResource: id, withExtension: "png", subdirectory: "CatalogIcons")
        #if DEBUG
        // `swift run` has no app bundle; use the reviewed icons from the source tree.
        if url == nil {
            var root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            while root.path != "/" && !FileManager.default.fileExists(atPath: root.appendingPathComponent("Package.swift").path) {
                root.deleteLastPathComponent()
            }
            url = root.appendingPathComponent("Resources/CatalogIcons/\(id).png")
        }
        #endif
        guard let url, let image = NSImage(contentsOf: url) else { missing.insert(id); return nil }
        let loaded = Asset(image: image, isOpaqueSquare: opaqueSquare(image))
        cache[id] = loaded
        return loaded
    }

    private static func opaqueSquare(_ image: NSImage) -> Bool {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let width = cg.width, height = cg.height
        guard width > 4, height > 4, abs(width - height) <= 2 else { return false }
        let bitmap = NSBitmapImageRep(cgImage: cg)
        let points = [(1, 1), (width - 2, 1), (1, height - 2), (width - 2, height - 2)]
        return points.allSatisfy { (bitmap.colorAt(x: $0.0, y: $0.1)?.alphaComponent ?? 0) > 0.92 }
    }
}

struct CatalogIcon: View {
    let entry: CatalogEntry
    let appURL: URL?
    var size: CGFloat = 46

    var body: some View {
        let radius = size * 0.24
        Group {
            if let appURL {
                AppIconView(path: appURL.path, size: size)
            } else if let asset = CatalogIconStore.asset(entry.id) {
                if asset.isOpaqueSquare {
                    Image(nsImage: asset.image).resizable().interpolation(.high).scaledToFill()
                } else {
                    Image(nsImage: asset.image).resizable().interpolation(.high).scaledToFit()
                        .padding(size * 0.08)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(hex: 0xF2F3F5))
                }
            } else {
                Text(String(entry.name.prefix(1)).uppercased())
                    .font(.switzer(size: size * 0.44, weight: .bold)).foregroundStyle(Palette.catalog(entry.category))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.elevated)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.surface))
        .accessibilityHidden(true)
    }
}

private struct StatusBadge: View {
    let entry: CatalogEntry
    let status: CatalogStatus?
    let queued: InstallState?
    var progress: OperationProgress? = nil
    var stale = false

    var body: some View {
        if let (icon, text, color) = summary {
            HStack(spacing: 5) {
                if queued == .installing { ScanPulse(color: color).scaleEffect(0.6).frame(width: 12, height: 12) } else { Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(color) }
                Text(text).lineLimit(1).foregroundStyle(Palette.muted)
            }
            .font(.smallLabel)
            .help(status.map { StatusLine.describe($0, entry: entry).1 } ?? "")
            .accessibilityElement(children: .combine)
            .accessibilityLabel(status.map { StatusLine.describe($0, entry: entry).1 } ?? text)
        }
    }

    /// Nil when the action button already says everything (an app you can simply add).
    private var summary: (String, String, Color)? {
        switch queued {
        case .queued: return ("clock", "Queued", Palette.blue)
        case .installing:
            guard let progress else { return ("arrow.down.circle", "Starting…", Palette.blue) }
            if progress.phase == .downloading, let percent = progress.downloadFraction {
                return ("arrow.down.circle", "Downloading \(Int((percent * 100).rounded()))%", Palette.blue)
            }
            if progress.phase == .downloading, let received = progress.downloadedBytes {
                return ("arrow.down.circle", "Downloading · " + bytes(received), Palette.blue)
            }
            return ("arrow.down.circle", progress.phase.title + "…", Palette.blue)
        default: break
        }
        switch status {
        case nil: return ("hourglass", "Checking…", Palette.slate)
        // Stale availability never claims "Ready"; the review re-checks before anything installs.
        case .available: return stale ? ("clock", "Not checked recently", Palette.slate) : nil
        case .installed(_, let version): return ("checkmark.circle.fill", version.isEmpty ? "Installed" : "Installed · \(version)", Palette.mint)
        case .installedElsewhere: return ("checkmark.circle", "Installed separately", Palette.mint)
        case .needsSetup(let manager): return ("shippingbox", "Needs \(manager.rawValue)", Palette.yellow)
        case .unavailable: return ("xmark.octagon", "Unavailable", Palette.peach)
        case .incompatible: return ("nosign", "Not compatible", Palette.peach)
        case .needsAttention: return ("exclamationmark.triangle", "Needs attention", Palette.yellow)
        case .external(let method): return ("arrow.up.right.square", method == .appStore ? "App Store" : "Publisher’s site", Palette.slate)
        }
    }
}

enum StatusLine {
    static func describe(_ status: CatalogStatus, entry: CatalogEntry) -> (String, String) {
        switch status {
        case .available: return ("checkmark.seal", "Ready to install with \(entry.install.method.sourceLabel)")
        case .installed(let source, let version): return ("checkmark.circle.fill", "Installed\(version.isEmpty ? "" : " · \(version)") · \(source)")
        case .installedElsewhere(let reason, _): return ("checkmark.circle", reason)
        case .needsSetup(let manager): return ("shippingbox", "Needs \(manager.rawValue) set up first")
        case .unavailable(let reason): return ("xmark.octagon", reason)
        case .incompatible(let reason): return ("nosign", reason)
        case .needsAttention(let reason): return ("exclamationmark.triangle", reason)
        case .external(let method): return ("arrow.up.right.square", method == .appStore ? "Get it from the App Store" : "Download from the publisher’s website")
        }
    }
}

private struct CatalogPrimaryAction: View {
    @EnvironmentObject private var model: AppModel
    let entry: CatalogEntry
    let status: CatalogStatus?
    let selected: Bool
    var compact = false
    var showDetails: (() -> Void)?

    var body: some View {
        if let state = model.queueItem(for: entry)?.state, !state.isFinished {
            EmptyView()
        } else {
            switch status {
            case nil:
                EmptyView()
            case .available:
                Button { model.toggleSelection(entry) } label: { Label(selected ? "Added" : "Add", systemImage: selected ? "checkmark" : "plus") }
                    .buttonStyle(ViperButtonStyle(selected ? .primary : .secondary, compact: compact))
                    .accessibilityLabel(selected ? "Remove \(entry.name) from selection" : "Add \(entry.name) to selection")
            case .installed, .installedElsewhere:
                if let url = model.installedAppURL(for: entry) {
                    Button { model.openApplication(url) } label: { Label("Open", systemImage: "arrow.up.forward.app") }
                        .buttonStyle(ViperButtonStyle(.secondary, compact: compact)).accessibilityLabel("Open \(entry.name)")
                }
            case .needsSetup(let manager):
                Button(compact ? "Set up" : "Set up \(manager.rawValue)") { model.prerequisite = manager }
                    .buttonStyle(ViperButtonStyle(.warning, compact: compact)).accessibilityLabel("Set up \(manager.rawValue)")
            case .external(let method):
                Button { model.openExternal((entry.install.url ?? entry.website).absoluteString) } label: { Label("Get", systemImage: "arrow.up.right") }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: compact)).accessibilityLabel("Get \(entry.name) from the \(method.sourceLabel)")
            case .unavailable, .incompatible, .needsAttention:
                if let showDetails {
                    Button("Why?", action: showDetails).buttonStyle(ViperButtonStyle(.secondary, compact: compact))
                        .accessibilityLabel("Why \(entry.name) can’t be installed")
                } else {
                    Button { model.openExternal(entry.website.absoluteString) } label: { Label("Website", systemImage: "arrow.up.right") }
                        .buttonStyle(ViperButtonStyle(.secondary, compact: compact)).accessibilityLabel("Visit the \(entry.name) website")
                }
            }
        }
    }
}

// MARK: - Details

private struct CatalogDetailSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let entry: CatalogEntry

    var body: some View {
        let status = model.status(for: entry)
        let metadata = entry.metadataKey.flatMap { model.catalogMetadata.items[$0] }
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 16) {
                CatalogIcon(entry: entry, appURL: model.installedAppURL(for: entry), size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name).font(.sheetTitle).tracking(-0.5)
                    Text(entry.publisher + " · " + (entry.kind == .app ? "Desktop app" : "Command-line tool"))
                        .font(.copy).foregroundStyle(Palette.muted)
                }
                Spacer()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(entry.summary).font(.switzer(size: 13.5)).foregroundStyle(Palette.ink.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                    if let status {
                        let (_, text) = StatusLine.describe(status, entry: entry)
                        HStack(spacing: 10) {
                            Circle().fill(status.isInstalled ? Palette.mint : Palette.ink.opacity(0.6)).frame(width: 6, height: 6)
                            Text(text).font(.switzer(size: 12.5, weight: .medium))
                        }
                    }
                    InfoCard(width: nil) {
                        detail("Category", entry.category.title)
                        InfoCardDivider()
                        detail("Source", sourceDescription)
                        InfoCardDivider()
                        detail("Price", entry.pricing.label)
                        InfoCardDivider()
                        detail("Account", entry.requiresAccount.map { $0 ? "Required to use" : "Not required" } ?? "Not verified")
                        InfoCardDivider()
                        detail("Compatibility", compatibility(metadata))
                        InfoCardDivider()
                        detail("Available version", metadata?.version ?? (entry.install.method.isDirect ? "Check availability to see" : "Shown by the \(entry.install.method.sourceLabel)"))
                        if entry.install.method == .npm {
                            InfoCardDivider()
                            detail("npm registry", metadata?.registryURL?.host ?? "Not checked")
                        }
                        InfoCardDivider()
                        detail("Last checked", metadata.map { RelativeDateTimeFormatter().localizedString(for: $0.checkedAt, relativeTo: Date()) } ?? "Not checked")
                    }
                    if let notes = entry.notes, !notes.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(notes, id: \.self) { NoticeLine(text: $0) }
                        }
                    }
                    if status?.isInstalled == true {
                        Footnote(text: "Newer versions from Homebrew, npm, and the App Store appear in Updates.")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 406)
            HStack {
                Button { model.openExternal(entry.website.absoluteString) } label: { Label("Official website", systemImage: "arrow.up.right") }
                    .buttonStyle(ViperButtonStyle(.secondary))
                CatalogPrimaryAction(entry: entry, status: status, selected: model.installSelection.contains(entry.id))
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(ViperButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }.padding(PageMetrics.sheetPadding).frame(width: 600).background(SheetBackground()).foregroundStyle(Palette.ink).environment(\.colorScheme, .dark)
    }

    private var sourceDescription: String {
        switch entry.install.method {
        case .homebrewCask: return "Homebrew cask “\(entry.install.package ?? "")”"
        case .homebrewFormula: return "Homebrew formula “\(entry.install.package ?? "")”"
        case .npm: return "npm package “\(entry.install.package ?? "")”"
        case .appStore: return "Mac App Store"
        case .vendor: return "Publisher’s website"
        }
    }

    private func compatibility(_ metadata: PackageMetadata?) -> String {
        var parts: [String] = []
        if let minimum = entry.minimumMacOS ?? metadata?.minimumMacOS { parts.append("macOS \(minimum) or later") }
        if entry.appleSiliconOnly == true || metadata?.appleSiliconOnly == true { parts.append("Apple silicon only") }
        if let node = metadata?.nodeRequirement { parts.append("Node.js \(node)") }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        return metadata == nil && entry.install.method.isDirect ? "Not checked yet" : "No known restrictions"
    }

    private func detail(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title).font(.copy).foregroundStyle(Palette.muted)
            Spacer(minLength: 12)
            Text(value).font(.copy).multilineTextAlignment(.trailing).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 9)
    }
}

// MARK: - Review

private struct InstallReviewSheet: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Review before installing").font(.sheetTitle).tracking(-0.5)
                Text("Check the sources and versions before installing.").font(.copy).foregroundStyle(Palette.muted)
            }
            if let review = model.installReview, let items = review.items {
                let installs = review.installable
                let others = items.filter { item in !installs.contains { $0.id == item.id } }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if !installs.isEmpty {
                            ListSection("Will install", detail: "\(installs.count)") {
                                ForEach(installs) { item in installRow(item) }
                            }
                        }
                        if !others.isEmpty {
                            ListSection("Won’t install", detail: "\(others.count)") {
                                ForEach(others) { item in skippedRow(item) }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(minHeight: 160, maxHeight: 440)
                Footnote(text: "Installs run one at a time using the exact packages listed. Homebrew and npm download from their own sources; being available there isn’t a guarantee that software is safe. If one install fails, earlier ones stay installed.")
                if !model.settings.allowReviewedChanges && !installs.isEmpty {
                    // The model refuses installs in read-only mode; say so here, where the button is, instead of failing silently behind the sheet.
                    NoticeLine(text: "Changes are off. Installing turns them on so Viper can run Homebrew or npm for the items you confirm. You can switch back in Settings.")
                }
                HStack {
                    Button("Cancel") { model.cancelReview() }.buttonStyle(ViperButtonStyle(.secondary)).keyboardShortcut(.cancelAction)
                    Spacer()
                    Button {
                        if !model.settings.allowReviewedChanges { model.settings.allowReviewedChanges = true }
                        withAnimation(Motion.smooth) { model.confirmInstall() }
                    } label: {
                        Label(installs.isEmpty ? "Nothing to install"
                              : (model.settings.allowReviewedChanges ? "" : "Turn on changes and ") + "Install \(installs.count) \(installs.count == 1 ? "item" : "items")",
                              systemImage: "arrow.down.circle")
                    }.buttonStyle(ViperButtonStyle()).disabled(installs.isEmpty)
                }
            } else {
                HStack(spacing: 12) {
                    ScanPulse()
                    Text(model.installReview?.progress ?? "").font(.copy)
                }.padding(.vertical, 30)
                Footnote(text: "Viper rechecks installed apps and asks each package manager for current details before anything is queued.")
                HStack { Spacer(); Button("Cancel") { model.cancelReview() }.buttonStyle(ViperButtonStyle(.secondary)).keyboardShortcut(.cancelAction) }
            }
        }.padding(PageMetrics.sheetPadding).frame(width: 640).background(SheetBackground()).foregroundStyle(Palette.ink).environment(\.colorScheme, .dark)
    }

    private func installRow(_ item: InstallPlanItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            CatalogIcon(entry: item.entry, appURL: nil, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.entry.name).font(.rowTitle)
                    Tag(text: item.entry.install.method.sourceLabel)
                }
                ForEach(item.details, id: \.self) {
                    Text($0).font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            RowValue(text: item.version ?? "Version unknown", muted: true)
        }
        .listRow(inset: 58)
    }

    private func skippedRow(_ item: InstallPlanItem) -> some View {
        let reason: String
        let blocked: Bool
        switch item.decision {
        case .skip(let text): reason = text; blocked = false
        case .blocked(let text): reason = text; blocked = true
        case .install: reason = ""; blocked = false
        }
        return HStack(alignment: .top, spacing: 12) {
            CatalogIcon(entry: item.entry, appURL: nil, size: 30)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.entry.name).font(.rowTitle)
                    if blocked { Tag(text: "Blocked", color: Palette.yellow) }
                }
                Text(reason).font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !item.entry.install.method.isDirect {
                Button(item.entry.install.method == .appStore ? "App Store" : "Website") { model.openExternal((item.entry.install.url ?? item.entry.website).absoluteString) }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
            } else if blocked {
                Button("Website") { model.openExternal(item.entry.website.absoluteString) }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
            }
        }
        .listRow(inset: 58)
    }
}

// MARK: - Queue

private struct InstallQueueCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let queue = model.installQueue
        let installed = queue.filter { if case .installed = $0.state { return true } else { return false } }.count
        let problems = queue.filter { if case .failed = $0.state { return true }; if case .needsAttention = $0.state { return true }; return false }.count
        let waiting = queue.filter { $0.state == .queued }.count
        VStack(alignment: .leading, spacing: PageMetrics.sectionHeaderSpacing) {
            SectionHeader(model.installing ? "Installing" : "Install queue finished",
                          detail: "\(installed) installed · \(problems) need\(problems == 1 ? "s" : "") a look · \(waiting) waiting") {
                if waiting > 0 {
                    Button("Cancel waiting") { model.cancelPendingInstalls() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                }
                if !model.installing {
                    Button("Clear list") { model.clearFinishedInstalls() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                }
            }
            if model.installing {
                let active = queue.filter { $0.state != .cancelled }
                QueueSummaryBar(finished: active.filter { $0.state.isFinished }.count, total: active.count,
                                current: active.first { $0.state == .installing }?.progress, title: "Overall progress")
            }
            if !model.installing && problems > 0 && installed > 0 {
                NoticeLine(text: "Some installs finished and some didn’t. The ones marked installed are ready to use.")
            }
            ListCard {
                LazyVStack(spacing: 0) {
                    ForEach(queue) { item in QueueRow(item: item) }
                }
            }
            Footnote(text: "One install runs at a time. Cancelling stops items that haven’t started; an install already in progress finishes safely.")
        }
    }
}

private struct QueueRow: View {
    @EnvironmentObject private var model: AppModel
    let item: InstallQueueItem

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                CatalogIcon(entry: item.entry, appURL: model.installedAppURL(for: item.entry), size: 32)
                RowText(title: item.entry.name, subtitle: "\(item.request.method.sourceLabel) “\(item.request.package)”")
                Spacer()
                Tag(text: item.state.label.capitalized, color: color, pulse: item.state == .installing)
                switch item.state {
                case .installed:
                    if let url = model.installedAppURL(for: item.entry) {
                        Button("Open") { model.openApplication(url) }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    }
                case .failed, .needsAttention, .cancelled:
                    Button("Retry") { model.reviewInstall([item.entry.id]) }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                        .disabled(model.installReview != nil || model.installing || model.checkingUpdates || model.refreshingCatalog || model.detectingInstalls).accessibilityLabel("Review \(item.entry.name) again")
                default: EmptyView()
                }
            }
            if item.state == .installing {
                OperationProgressView(progress: item.progress ?? OperationProgress(phase: .preparing, detail: "Starting…"), startedAt: item.startedAt)
            } else if item.state == .queued {
                QueueWaitingLine(position: model.installQueue.filter { $0.state == .queued || $0.state == .installing }.firstIndex { $0.id == item.id } ?? 1)
            }
            if let message {
                Text(message).font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 44)
            }
            if !item.log.isEmpty {
                Disclosure("Package manager output") {
                    Text(item.log).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.well))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.line, lineWidth: 1).allowsHitTesting(false))
                        .foregroundStyle(Palette.muted)
                        .padding(.top, 6)
                }.font(.captionText).padding(.leading, 44)
            }
        }
        .listRow(inset: 60)
        .animation(Motion.smooth, value: item.state)
    }

    private var color: Color {
        switch item.state {
        case .installed: return Palette.mint
        case .failed: return Palette.peach
        case .needsAttention: return Palette.yellow
        case .installing: return Palette.blue
        default: return Palette.muted
        }
    }

    private var message: String? {
        switch item.state {
        case .installed(let version): return "Installed version \(version) and confirmed with \(item.request.runtime.manager.rawValue)."
        case .failed(let reason), .needsAttention(let reason): return reason
        case .cancelled: return "Cancelled before it started. Nothing was changed."
        default: return nil
        }
    }
}

// MARK: - Prerequisites

private struct PrerequisiteSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let manager: PackageManager

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("One-time setup").font(.captionText).foregroundStyle(Palette.muted)
                Text(manager == .homebrew ? "Set up Homebrew" : "Set up Node.js and npm").font(.sheetTitle).tracking(-0.5)
            }
            Text(manager == .homebrew
                 ? "Homebrew is a free, widely used package manager for Mac. Viper uses it to install apps and tools without dragging disk images around."
                 : "npm is the package manager that comes with Node.js. Viper uses it to install command-line tools such as AI coding agents.")
                .font(.copy).foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 10) {
                step(1, manager == .homebrew
                     ? "Open brew.sh and follow the official instructions. The installer runs in Terminal and asks for your Mac password."
                     : "Download the official installer from nodejs.org. If Homebrew is already set up, you can add Node.js from this catalog instead.")
                step(2, manager == .homebrew
                     ? "When it finishes, follow any “Next steps” it shows. Viper doesn’t run the installer or change your shell settings for you."
                     : "Viper doesn’t install Node.js silently or change your shell settings for you.")
                step(3, "Come back to Viper and choose Refresh.")
            }
            HStack {
                Button { model.openExternal(manager == .homebrew ? "https://brew.sh" : "https://nodejs.org/en/download") } label: {
                    Label(manager == .homebrew ? "Open brew.sh" : "Open nodejs.org", systemImage: "arrow.up.right")
                }.buttonStyle(ViperButtonStyle())
                Button("Refresh") { model.refreshDiscover(); dismiss() }.buttonStyle(ViperButtonStyle(.secondary))
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(ViperButtonStyle(.secondary)).keyboardShortcut(.defaultAction)
            }
        }.padding(PageMetrics.sheetPadding).frame(width: 560).background(SheetBackground()).foregroundStyle(Palette.ink).environment(\.colorScheme, .dark)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)").font(.switzer(size: 11.5, weight: .semibold)).monospacedDigit().frame(width: 24, height: 24)
                .overlay(Circle().strokeBorder(Palette.lineStrong, lineWidth: 1))
            Text(text).font(.copy).fixedSize(horizontal: false, vertical: true)
        }
    }
}
