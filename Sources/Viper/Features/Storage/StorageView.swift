import SwiftUI
import ViperCore

private enum StorageListKind: String, CaseIterable, Hashable {
    case largest = "Largest"
    case old = "Old"
}

struct StorageView: View {
    @EnvironmentObject private var model: AppModel
    @State private var filter: StorageCategory?
    @State private var search = ""
    @State private var listKind: StorageListKind = .largest
    @State private var minimumBytes: Int64 = 0
    @State private var olderThan: Int?
    @State private var dateBasis: StorageDateBasis = .modified
    var body: some View {
        PageHeading("Storage explorer", subtitle: displayPath(model.selectedFolder)) {
            Button { model.chooseFolder() } label: { Label("Choose folder", systemImage: "folder") }
                .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                .disabled(model.scanning || model.storageCleanup.working)
            if model.scanning {
                Button("Cancel scan") { model.cancelScan() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
            } else {
                Button { filter = nil; search = ""; model.startScan() } label: { Label(model.scan == nil ? "Scan" : "Scan again", systemImage: "arrow.clockwise") }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(model.storageCleanup.working)
            }
        }
        .onChange(of: model.selectedFolder) { _, _ in filter = nil; search = ""; listKind = .largest; minimumBytes = 0; olderThan = nil; dateBasis = .modified }
        if model.scanning {
            StorageScanProgressView(progress: model.scanProgress)
        } else if let message = model.scanMessage {
            NoticeLine(text: message, color: model.scan == nil ? Palette.blue : Palette.mint)
        }
        if let result = model.scan {
            if !model.storageCleanup.outcomes.isEmpty { CleanupResultCard(target: .storage) }
            if !model.storageSelection.isEmpty || model.storageCleanup.working {
                let selected = model.selectedStorageCleanupFiles(for: result)
                CleanupActionBar(target: .storage, count: selected.count, size: selected.reduce(0) { $0 + $1.allocatedBytes }) { model.withChangeConsent { model.cleanSelected(.storage) } }
            }
            scanSummary(result)
            fileList(result)
            DuplicateSection()
        } else if !model.scanning {
            if let summary = model.scanSummary, summary.root == model.selectedFolder.path {
                savedSummary(summary)
            } else {
                EmptyPanel(icon: "folder", title: "See where your space goes",
                           detail: "Scan a folder to map it and list up to \(model.settings.storageResultLimit.formatted()) of its largest files. Downloads is a good first look.")
            }
            DuplicateSection()
        }
        Footnote(text: "Scans stay on this volume. Cloud-only files and symbolic links are skipped, and your exclusions and hidden-file preference apply.")
    }

    private func savedSummary(_ summary: StoredScanSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Last scan", detail: summary.completedAt.formatted(date: .abbreviated, time: .shortened))
            StatsCard(stats: [
                .init(label: "On disk", value: bytes(summary.allocatedBytes), caption: "Estimate from the last scan"),
                .init(label: "Files", value: summary.files.formatted())
            ])
            if !summary.largestFolders.isEmpty {
                ListCard {
                    ForEach(summary.largestFolders, id: \.path) { folder in
                        HStack(spacing: 12) {
                            RowGlyph(symbol: "folder", size: 28)
                            RowText(title: folder.name)
                            Spacer()
                            RowValue(text: bytes(folder.allocatedBytes), muted: true)
                            Button("Look inside") { model.lookInside(URL(fileURLWithPath: folder.path)) }
                                .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(model.storageCleanup.working)
                        }
                        .listRow(inset: 56)
                    }
                }
            }
            Footnote(text: "Scan again to see the largest files.")
        }
    }

    private func scanSummary(_ result: ScanResult) -> some View {
        VStack(alignment: .leading, spacing: PageMetrics.sectionSpacing) {
            if !model.storageCleanup.outcomes.isEmpty {
                NoticeLine(text: "This scan predates the cleanup above. Scan again to update the map and totals.", color: Palette.blue)
            } else if Date().timeIntervalSince(result.completedAt) > 1_800 {
                NoticeLine(text: "This scan is over 30 minutes old. Sizes may have changed; scan again for current numbers.", color: Palette.blue)
            }
            StatsCard(stats: [
                .init(label: "On disk", value: bytes(result.allocatedBytes), caption: "Not reclaimable space"),
                .init(label: "Files counted", value: result.files.formatted(),
                      caption: "Scanned " + RelativeDateTimeFormatter().localizedString(for: result.completedAt, relativeTo: Date())),
                .init(label: "Coverage", value: result.hasLimitedCoverage ? "Partial" : "Complete",
                      caption: result.unreadableCount > 0 ? "\(result.unreadableCount.formatted()) unreadable" : "Everything readable",
                      tint: result.hasLimitedCoverage ? Palette.yellow : nil)
            ])
            StorageMapCard(result: result).disabled(model.storageCleanup.working)
            fileTypes(result)
        }
    }

    private func fileTypes(_ result: ScanResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("By file type") {
                if filter != nil {
                    Button("Show all") { filter = nil }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                if result.allocatedBytes > 0 {
                    CategoryBar(result: result).accessibilityHidden(true)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], alignment: .leading, spacing: 6) {
                        ForEach(StorageCategory.allCases) { category in
                            if let size = result.categories[category], size > 0 {
                                CategoryChip(category: category, size: size, total: result.allocatedBytes, selected: filter == category) {
                                    filter = filter == category ? nil : category
                                }
                            }
                        }
                    }
                } else {
                    Text("No allocated file space to break down in this folder.").font(.copy).foregroundStyle(Palette.muted)
                }
            }
            .padding(18)
            .background(TileSurface(radius: PageMetrics.cardRadius))
            Disclosure("How this is counted") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("File contents: \(bytes(result.logicalBytes)). Allocated disk space: \(bytes(result.allocatedBytes)). APFS clones, compression, snapshots, and purgeable storage can make these totals differ from your disk’s used space. These are not reclaimable-space estimates.")
                    Text("Skipped: \(result.skippedLinks) symbolic links, \(result.skippedCloudItems) cloud-only items, \(result.duplicateHardLinks) duplicate hard links, and \(result.omittedVolumes) entries on other volumes.")
                    Text("Unreadable items: \(result.unreadableCount). Categories are estimates based on file extensions and locations; system files are not independently classified.")
                    ForEach(result.unreadableExamples, id: \.self) { Text($0).textSelection(.enabled) }
                    if result.unreadableCount > 0 {
                        Button("Allow Full Disk Access…") { model.openSettings("com.apple.preference.security?Privacy_AllFiles") }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    }
                }.font(.captionText).foregroundStyle(Palette.muted).padding(.top, 8)
            }.font(.captionText)
        }
    }

    private func fileList(_ result: ScanResult) -> some View {
        let removed = Set(model.storageCleanup.outcomes.filter { $0.result.succeeded && !$0.restored }.map(\.id))
        let source = listKind == .largest ? result.largestFiles : result.oldestFiles
        let visible = source.filter { !removed.contains($0.id) }
        let matches = StorageFileList.match(visible, minimumBytes: minimumBytes, category: filter, basis: dateBasis, olderThan: olderThan,
                                            search: search, excluded: Set(model.settings.keptFiles))
        let ageSelection = StorageFileList.selection(forAgeOf: matches.files)
        return VStack(alignment: .leading, spacing: PageMetrics.sectionHeaderSpacing) {
            SectionHeader(listKind == .largest ? "Largest files" : "Large, old files",
                          detail: listKind == .largest ? "Top \(result.largestFiles.count)" : "\(bytes(StorageFileList.oldCandidateMinimum)) and up") {
                SegmentedTabs(options: StorageListKind.allCases, title: \.rawValue, selection: $listKind)
                    .accessibilityIdentifier("storage.fileList")
                    .help(dateExplanation)
            }
            VStack(spacing: 10) {
                SearchField(placeholder: "Search these files", text: $search)
                HStack(spacing: 10) {
                    ViperSelect(title: "Category", selection: $filter, options: [("All types", Optional<StorageCategory>.none)] + StorageCategory.allCases.map { ($0.rawValue, Optional($0)) })
                    ViperSelect(title: "Minimum size", selection: $minimumBytes, options: sizeOptions)
                    ViperSelect(title: "Date", selection: $dateBasis, options: [("Modified", StorageDateBasis.modified), ("Last opened", StorageDateBasis.opened)])
                    ViperSelect(title: "Age", selection: $olderThan, options: ageOptions)
                }
            }
            .accessibilityIdentifier("storage.filters")
            if matches.unknownDates > 0 {
                NoticeLine(text: "\(matches.unknownDates) file\(matches.unknownDates == 1 ? "" : "s") \(matches.unknownDates == 1 ? "has" : "have") no \(dateBasis == .modified ? "modification" : "last-opened") date, so this age filter leaves \(matches.unknownDates == 1 ? "it" : "them") out. Unknown doesn’t mean old.", color: Palette.blue)
                    .accessibilityIdentifier("storage.unknownDates")
            }
            if matches.files.isEmpty {
                EmptyPanel(icon: "doc.text.magnifyingglass", title: "No matching files", detail: emptyFileMessage(result))
            } else {
                ListCard {
                    LazyVStack(spacing: 0) {
                        ForEach(matches.files) { file in
                            FileRow(file: file, ageSelected: ageSelection.contains(file.id))
                        }
                    }
                }
            }
            Footnote(text: (matches.kept > 0 ? "\(matches.kept) kept file\(matches.kept == 1 ? "" : "s") hidden; manage them in Settings. " : "")
                     + "Large or old doesn’t mean unneeded. Nothing is ticked by age, personal files stay unticked until you choose them, and each file is checked again before it moves to the Trash.")
        }
    }

    private var dateExplanation: String {
        listKind == .old
            ? "Modified is when the contents last changed. Last opened is the file system’s recorded read time. This list keeps files of at least \(bytes(StorageFileList.oldCandidateMinimum)) with a known modification date. A missing date stays unknown."
            : "Modified is when the contents last changed. Last opened is the file system’s recorded read time, and a missing one stays unknown. It is not treated as the modification date."
    }

    private var sizeOptions: [(String, Int64)] {
        [("Any size", 0), ("10 MB", 10_000_000), ("100 MB", 100_000_000), ("1 GB", 1_000_000_000)]
    }

    private var ageOptions: [(String, Int?)] {
        [("Any date", nil), ("Older than 30 days", 30), ("Older than 6 months", 182), ("Older than 1 year", 365), ("Older than 2 years", 730)]
    }

    private func emptyFileMessage(_ result: ScanResult) -> String {
        if result.files == 0 { return "No accessible regular files were found in this folder." }
        if listKind == .old, result.oldestFiles.isEmpty {
            return "No files of at least \(bytes(StorageFileList.oldCandidateMinimum)) had a recorded modification date."
        }
        let retained = listKind == .largest ? result.largestFiles.count : result.oldestFiles.count
        return "No files match these filters within the \(retained) retained results."
    }
}

private struct FileRow: View {
    @EnvironmentObject private var model: AppModel
    let file: StorageFile
    /// Always false. Age filtering must not check the box, including for personal files.
    var ageSelected = false
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let blocked = StorageCleanup.blockedReason(file.url)
        let personal = StorageFileList.isPersonal(file.category)
        let selected = model.storageSelection.contains(file.id)
        HStack(spacing: 12) {
            Toggle(isOn: Binding(get: { selected || ageSelected }, set: { on in
                if on { model.storageSelection.insert(file.id) } else { model.storageSelection.remove(file.id) }
            })) { EmptyView() }
                .toggleStyle(.checkbox).disabled(blocked != nil || model.storageCleanup.working)
                .help(blocked ?? (personal ? "Personal file. Age does not select it; you can choose it yourself." : "Select to move to the Trash"))
                .accessibilityLabel("Select \(file.url.lastPathComponent)")
            FileKindGlyph(category: file.category)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(file.url.lastPathComponent).font(.rowTitle).lineLimit(1).truncationMode(.middle)
                    if personal { Tag(text: "Personal") }
                }
                Text(dateLine).font(.captionText).foregroundStyle(Palette.muted).lineLimit(1)
                    .accessibilityIdentifier("storage.dates.\(file.url.lastPathComponent)")
                Text(blocked.map { "Can’t be removed here · " + $0 } ?? displayPath(file.url.deletingLastPathComponent()))
                    .font(.smallText).foregroundStyle(Palette.faint)
                    .lineLimit(1).truncationMode(.middle)
            }.help(file.url.path)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button { model.quickLook(file.url) } label: { Image(systemName: "eye") }
                    .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).help("Quick Look").accessibilityLabel("Quick Look \(file.url.lastPathComponent)")
                Button { model.reveal(file.url) } label: { Image(systemName: "arrow.up.right.square") }
                    .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).help("Reveal in Finder").accessibilityLabel("Reveal \(file.url.lastPathComponent) in Finder")
                Button { model.keepStorageFile(file) } label: { Image(systemName: "pin") }
                    .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).help("Keep this file. It stays on disk and leaves this cleanup list.")
                    .accessibilityLabel("Keep \(file.url.lastPathComponent)")
                    .disabled(model.storageCleanup.working)
            }
            .opacity(hovering ? 1 : 0.8)
            RowValue(text: bytes(file.allocatedBytes)).frame(minWidth: 64, alignment: .trailing)
        }
        .listRow(hovering: hovering, selected: selected, inset: 72)
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .onHover { hovering = $0 }
    }

    private var dateLine: String {
        "Modified \(StorageViewDate.phrase(file.modified)) · Last opened \(StorageViewDate.phrase(file.opened))"
    }
}

/// A file's type as a rounded-square badge tinted by its category, matching `RowGlyph`.
private struct FileKindGlyph: View {
    let category: StorageCategory
    var body: some View {
        RowGlyph(symbol: symbol, size: 30, tint: Palette.category(category))
    }

    private var symbol: String {
        switch category {
        case .applications: return "square.grid.2x2"
        case .documents: return "doc.text"
        case .images: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .archives: return "archivebox"
        case .development: return "chevron.left.forwardslash.chevron.right"
        case .other: return "doc"
        }
    }
}

/// One file type in the breakdown: colour dot, name, share, and size. Selecting it filters the file list.
private struct CategoryChip: View {
    let category: StorageCategory
    let size: Int64
    let total: Int64
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PageMetrics.controlRadius, style: .continuous)
        Button(action: action) {
            HStack(spacing: 8) {
                Circle().fill(Palette.category(category)).frame(width: 7, height: 7)
                Text(category.rawValue).font(.switzer(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 6)
                Text(bytes(size)).font(.captionText).monospacedDigit().foregroundStyle(selected ? Palette.ink : Palette.muted)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background {
                shape.fill(selected ? Palette.selection : (hovering ? Palette.hover : .clear))
                    .overlay(shape.strokeBorder(Palette.blue.opacity(selected ? 0.30 : 0), lineWidth: 1))
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .modifier(FocusHalo(kind: .rounded(PageMetrics.controlRadius)))
        .accessibilityLabel("\(category.rawValue), \(bytes(size)), \(storageShare(size, of: total)) of this scan")
        .accessibilityHint("Filter the largest-file list")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("\(storageShare(size, of: total)) of this scan")
    }
}

private enum StorageViewDate {
    static func phrase(_ date: Date?) -> String {
        guard let date else { return "unknown" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

private func storageShare(_ count: Int64, of total: Int64) -> String {
    guard count > 0 else { return "0%" }
    let percent = 100 * Double(count) / Double(max(1, total))
    if percent < 0.1 { return "<0.1%" }
    if percent < 1 { return String(format: "%.1f%%", percent) }
    return "\(Int(percent.rounded()))%"
}

private func mapColor(_ item: StorageMapItem, index: Int) -> Color {
    if item.kind == .remaining { return Palette.seriesRest }
    // Space keeps its original tile order; the Website theme leads with the site's orange.
    let order = [0, 1, 3, 2, 4, 7]
    return Palette.series[order[index % order.count]]
}

private func mapDescription(_ item: StorageMapItem, total: Int64) -> String {
    let kind = item.kind == .folder ? "folder" : item.kind == .file ? "file" : "group"
    return "\(item.name) \(kind), \(bytes(item.allocatedBytes)), \(storageShare(item.allocatedBytes, of: total)) of this scan, \(item.files.formatted()) \(item.files == 1 ? "file" : "files")"
}

private struct StorageMapCard: View {
    @EnvironmentObject private var model: AppModel
    let result: ScanResult

    var body: some View {
        let items = result.mapItems
        let shownFolders = Set(items.filter { $0.kind == .folder }.compactMap(\.url))
        let moreFolders = result.largestFolders.filter { !shownFolders.contains($0.url) }
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Space map", detail: "\(bytes(result.allocatedBytes)) inside \(result.root.lastPathComponent)") {
                if result.hasLimitedCoverage { Tag(text: "Partial scan", color: Palette.yellow) }
            }
            if items.isEmpty {
                EmptyPanel(icon: "square.grid.3x3.square", title: "Nothing to map", detail: "There’s no allocated file space to map in this folder.")
            } else {
                VStack(spacing: 0) {
                    StorageTreemap(items: items, total: result.allocatedBytes, activate: activate)
                        .frame(height: 280).padding(6)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Space map for \(result.root.lastPathComponent)")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 4), GridItem(.flexible(), spacing: 4)], spacing: 2) {
                        ForEach(items.indices, id: \.self) { index in
                            StorageMapLegend(item: items[index], color: mapColor(items[index], index: index),
                                             total: result.allocatedBytes, activate: activate)
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 8)
                    .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
                }
                .background(TileSurface(radius: PageMetrics.cardRadius))
                if !moreFolders.isEmpty {
                    Disclosure("More folders (\(moreFolders.count))") {
                        ListCard {
                            ForEach(moreFolders, id: \.url) { folder in
                                HStack(spacing: 12) {
                                    RowGlyph(symbol: "folder", size: 28)
                                    RowText(title: folder.name, subtitle: "\(folder.files.formatted()) files")
                                    Spacer(minLength: 8)
                                    RowValue(text: bytes(folder.allocatedBytes), muted: true)
                                    Button("Look inside") { model.lookInside(folder.url) }
                                        .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                                }
                                .listRow(inset: 56)
                            }
                        }.padding(.top, 8)
                    }.font(.captionText)
                }
                Footnote(text: "Click a folder to look inside, or a file to reveal it in Finder. Smaller items are grouped as Other.")
            }
        }
    }

    private func activate(_ item: StorageMapItem) {
        guard let url = item.url else { return }
        switch item.kind {
        case .folder: model.lookInside(url)
        case .file: model.reveal(url)
        case .remaining: break
        }
    }
}

private struct StorageTreemap: View {
    let items: [StorageMapItem]
    let total: Int64
    let activate: (StorageMapItem) -> Void

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                ForEach(StorageMapLayout.tiles(items, in: CGRect(origin: .zero, size: geometry.size))) { tile in
                    StorageMapTile(item: tile.item, color: mapColor(tile.item, index: tile.index),
                                   total: total, activate: activate)
                        .frame(width: max(0, tile.rect.width - 6), height: max(0, tile.rect.height - 6))
                        .position(x: tile.rect.midX, y: tile.rect.midY)
                }
            }
        }
    }
}

private struct StorageMapTile: View {
    let item: StorageMapItem
    let color: Color
    let total: Int64
    let activate: (StorageMapItem) -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if item.url != nil {
                Button { activate(item) } label: { surface }
                    .buttonStyle(.plain)
                    .modifier(FocusHalo(kind: .rounded(PageMetrics.controlRadius)))
                    .onHover { hovering = $0 }
                    .animation(reduceMotion ? nil : Motion.hover, value: hovering)
                    .accessibilityLabel(mapDescription(item, total: total))
                    .accessibilityHint(item.kind == .folder ? "Scan inside this folder" : "Reveal this file in Finder")
            } else {
                surface.accessibilityElement(children: .ignore).accessibilityLabel(mapDescription(item, total: total))
            }
        }
        .help(item.url?.path ?? mapDescription(item, total: total))
    }

    private var surface: some View {
        GeometryReader { geometry in
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            ZStack(alignment: .topLeading) {
                shape.fill(color.opacity(hovering ? 0.23 : 0.12))
                shape.strokeBorder(color.opacity(hovering ? 0.7 : 0.28), lineWidth: 1)
                if geometry.size.width >= 90 && geometry.size.height >= 48 {
                    VStack(alignment: .leading, spacing: 4) {
                        if geometry.size.height >= 98 {
                            HStack {
                                Spacer()
                                if item.url != nil {
                                    Image(systemName: item.kind == .folder ? "folder" : "doc")
                                        .font(.system(size: 10)).foregroundStyle(Palette.ink.opacity(0.7))
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        Text(item.name).font(.switzer(size: geometry.size.width < 140 ? 11 : 13, weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        if geometry.size.width >= 140 && geometry.size.height >= 100 {
                            Text("\(bytes(item.allocatedBytes)) · \(storageShare(item.allocatedBytes, of: total))")
                                .font(.smallText).monospacedDigit().foregroundStyle(Palette.ink.opacity(0.8))
                                .lineLimit(1)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .clipShape(shape)
            .contentShape(shape)
        }
    }
}

private struct StorageMapLegend: View {
    let item: StorageMapItem
    let color: Color
    let total: Int64
    let activate: (StorageMapItem) -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if item.url != nil {
                Button { activate(item) } label: { content }
                    .buttonStyle(.plain)
                    .modifier(FocusHalo(kind: .rounded(PageMetrics.controlRadius)))
                    .onHover { hovering = $0 }
                    .animation(reduceMotion ? nil : Motion.hover, value: hovering)
                    .accessibilityLabel(mapDescription(item, total: total))
                    .accessibilityHint(item.kind == .folder ? "Scan inside this folder" : "Reveal this file in Finder")
            } else {
                content.accessibilityElement(children: .ignore).accessibilityLabel(mapDescription(item, total: total))
            }
        }
        .help(item.url?.path ?? mapDescription(item, total: total))
    }

    private var content: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(item.name).font(.switzer(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(bytes(item.allocatedBytes)).font(.smallLabel).monospacedDigit()
            Text(storageShare(item.allocatedBytes, of: total)).font(.switzer(size: 10)).monospacedDigit().foregroundStyle(Palette.muted)
            if item.url != nil {
                Image(systemName: item.kind == .folder ? "folder" : "doc")
                    .font(.system(size: 9)).foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: PageMetrics.controlRadius, style: .continuous).fill(hovering ? Palette.hover : .clear)
        }
        .contentShape(RoundedRectangle(cornerRadius: PageMetrics.controlRadius, style: .continuous))
    }
}

private struct StorageMapLayout {
    struct Tile: Identifiable {
        let index: Int
        let item: StorageMapItem
        let rect: CGRect
        var id: String { item.id }
    }

    static func tiles(_ items: [StorageMapItem], in rect: CGRect) -> [Tile] {
        place(items.enumerated().map { (index: $0.offset, item: $0.element) }, in: rect)
    }

    private static func place(_ items: [(index: Int, item: StorageMapItem)], in rect: CGRect) -> [Tile] {
        guard let first = items.first else { return [] }
        guard items.count > 1 else { return [Tile(index: first.index, item: first.item, rect: rect)] }
        let total = items.reduce(0.0) { $0 + Double($1.item.allocatedBytes) }
        let middle = total / 2
        var firstTotal = Double(first.item.allocatedBytes)
        var split = 1
        while split < items.count - 1 {
            let next = Double(items[split].item.allocatedBytes)
            if abs(firstTotal - middle) <= abs(firstTotal + next - middle) { break }
            firstTotal += next
            split += 1
        }
        let fraction = CGFloat(firstTotal / total)
        let leading: CGRect
        let trailing: CGRect
        if rect.width >= rect.height {
            let x = rect.minX + rect.width * fraction
            leading = CGRect(x: rect.minX, y: rect.minY, width: x - rect.minX, height: rect.height)
            trailing = CGRect(x: x, y: rect.minY, width: rect.maxX - x, height: rect.height)
        } else {
            let y = rect.minY + rect.height * fraction
            leading = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: y - rect.minY)
            trailing = CGRect(x: rect.minX, y: y, width: rect.width, height: rect.maxY - y)
        }
        return place(Array(items[..<split]), in: leading) + place(Array(items[split...]), in: trailing)
    }
}

private struct CategoryBar: View {
    let result: ScanResult
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let visible = StorageCategory.allCases.filter { (result.categories[$0] ?? 0) > 0 }
        let gap: CGFloat = 2
        GeometryReader { geometry in
            let width = max(0, geometry.size.width - CGFloat(max(0, visible.count - 1)) * gap)
            HStack(spacing: gap) {
                ForEach(visible) { category in
                    let size = result.categories[category] ?? 0
                    let color = Palette.category(category)
                    let segment = width * CGFloat(size) / CGFloat(max(1, result.allocatedBytes)) * (shown ? 1 : 0)
                    // Flat, square-ended blocks, like a printed stacked bar.
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(color).frame(width: segment)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 8)
        .background {
            FlatTrack(radius: 2)
        }
        .onAppear { if reduceMotion { shown = true } else { withAnimation(.spring(response: 1, dampingFraction: 0.85).delay(0.1)) { shown = true } } }
    }
}

private struct StorageScanProgressView: View {
    @ObservedObject var progress: ScanProgressModel

    var body: some View {
        HStack(spacing: 12) {
            ScanPulse()
            VStack(alignment: .leading, spacing: 3) {
                Text("Looking through your files…").font(.rowTitle)
                if let current = progress.storage {
                    Text("\(current.files.formatted()) files · \(bytes(current.allocatedBytes)) on disk · \(current.currentFolder)")
                        .font(.smallText).foregroundStyle(Palette.muted).lineLimit(1)
                } else {
                    Text("Preparing the scan. You can cancel at any time.").font(.smallText).foregroundStyle(Palette.muted)
                }
            }
        }
    }
}
