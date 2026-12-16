import AppKit
import SwiftUI
import ViperCore

enum UninstallerFilter: String, CaseIterable { case all = "All", apps = "Apps", tools = "Tools" }

private enum UninstallerItem: Identifiable {
    case app(InstalledApplication)
    case tool(CommandLinePackage)
    var id: String {
        switch self {
        case .app(let app): return "app:" + app.id
        case .tool(let tool): return "tool:" + tool.id
        }
    }
    var name: String {
        switch self {
        case .app(let app): return app.name
        case .tool(let tool): return tool.name
        }
    }
}

struct UninstallerView: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var showSystem = false
    @State private var showDependencies = false
    @State private var filter: UninstallerFilter = .all
    @State private var sort: AppInventoryOrder.Sort = .name
    private var applications: [InstalledApplication] {
        guard filter != .tools else { return [] }
        let visible = (model.inventory?.applications ?? []).filter { app in
            (showSystem || !app.isSystem)
                && (search.isEmpty || app.name.localizedCaseInsensitiveContains(search) || (app.bundleIdentifier?.localizedCaseInsensitiveContains(search) ?? false))
        }
        return AppInventoryOrder.sorted(visible, by: sort) { model.appFacts($0) }
    }
    private var tools: [CommandLinePackage] {
        guard filter != .apps else { return [] }
        return (model.commandLine?.packages ?? []).filter { tool in
            (showDependencies || (!tool.isDependency && !tool.isBundledWithRuntime))
                && (search.isEmpty || tool.name.localizedCaseInsensitiveContains(search) || tool.package.localizedCaseInsensitiveContains(search) || tool.commands.contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }
    private var items: [UninstallerItem] {
        let apps = applications.map(UninstallerItem.app)
        let sortedTools = tools.map(UninstallerItem.tool).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return sort == .name ? (apps + sortedTools).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } : apps + sortedTools
    }
    var body: some View {
        PageHeading("Uninstaller", subtitle: "Remove apps completely, along with the files they leave behind.") {
            if filter != .tools {
                if model.appSizeTask != nil {
                    Button("Cancel sizes") { model.cancelAppSizeMeasurement() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                        .accessibilityIdentifier("uninstaller.cancelSizes")
                } else {
                    Button { model.measureAppSizes() } label: { Label("Measure sizes", systemImage: "ruler") }
                        .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                        .disabled(model.inventory?.applications.isEmpty != false)
                        .help("Measures each app bundle. Files an app keeps elsewhere are counted when you review it.")
                        .accessibilityIdentifier("uninstaller.measureSizes")
                }
            }
            Button { model.loadApplications() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(model.inventoryLoading || model.commandLineLoading)
        }
        PageToolbar {
            SearchField(placeholder: "Find an app or tool", text: $search)
            SegmentedTabs(options: UninstallerFilter.allCases, title: \.rawValue, selection: $filter)
            if filter != .tools {
                ViperSelect(title: "Sort", selection: $sort, options: AppInventoryOrder.Sort.allCases.map { ($0.rawValue, $0) }).frame(width: 150)
                    .accessibilityIdentifier("uninstaller.sort")
            }
            OptionsMenu(title: "Show") {
                Toggle("macOS apps", isOn: $showSystem).disabled(filter == .tools)
                Toggle("Dependencies and bundled tools", isOn: $showDependencies).disabled(filter == .apps)
            }
            .help("Show macOS apps or package dependencies")
        }
        if model.inventoryLoading && filter != .tools {
            loadingLine("Reading application folders…")
        } else if let message = model.inventoryMessage, filter != .tools {
            NoticeLine(text: message, color: Palette.blue)
        }
        if filter != .apps {
            if model.commandLineLoading {
                loadingLine("Reading Homebrew and npm packages…")
            } else if let message = model.commandLineMessage {
                NoticeLine(text: message, color: Palette.blue)
            }
        }
        if items.isEmpty && !(filter != .tools && model.inventoryLoading) && !(filter != .apps && model.commandLineLoading) {
            EmptyPanel(icon: "app.dashed", title: "Nothing matches", detail: "Try another search or filter. Viper reads standard application folders plus Homebrew and global npm packages.")
        } else if !items.isEmpty {
            let appItems = items.filter { if case .app = $0 { return true } else { return false } }
            let toolItems = items.filter { if case .tool = $0 { return true } else { return false } }
            if !appItems.isEmpty {
                ListSection("Apps", detail: "\(applications.count)") {
                    LazyVStack(spacing: 0) {
                        ForEach(appItems) { item in
                            if case .app(let app) = item {
                                ApplicationRow(app: app, facts: model.appFacts(app)) { model.beginUninstall(.app(app)) }
                            }
                        }
                    }
                }
            }
            if !toolItems.isEmpty {
                ListSection("Command-line tools", detail: "\(tools.count)") {
                    LazyVStack(spacing: 0) {
                        ForEach(toolItems) { item in
                            if case .tool(let tool) = item {
                                ToolRow(tool: tool) { model.beginUninstall(.tool(tool)) }
                            }
                        }
                    }
                }
            }
        }
        if model.inventory != nil || model.commandLine != nil {
            VStack(alignment: .leading, spacing: 10) {
                Disclosure("Where Viper looked") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(model.inventory?.searchedFolders ?? [], id: \.self) { Text($0) }
                        ForEach(model.commandLine?.checks ?? []) { check in
                            Text("\(check.name): \(check.detail)").foregroundStyle(check.succeeded ? Palette.muted : Palette.ink)
                        }
                        Text("Apps elsewhere, tools installed without Homebrew or npm, and unmounted drives are not included. An App Store receipt is a source hint; it does not verify an app’s authenticity.")
                        if let unavailable = model.inventory?.unavailableFolders, !unavailable.isEmpty {
                            Text("Unavailable locations: \(unavailable.joined(separator: ", "))")
                        }
                    }.font(.captionText).foregroundStyle(Palette.muted).padding(.top, 8)
                }.font(.captionText)
                Footnote(text: "Sizes cover the app bundle only. “Use unknown” doesn’t mean unused.")
            }
        }
        Color.clear.frame(height: 0)
            .task {
                if model.inventory == nil { model.loadApplications() }
                else if model.commandLine == nil { model.loadCommandLineTools() }
            }
            .sheet(item: Binding(get: { model.uninstallSession }, set: { if $0 == nil { model.closeUninstall() } })) { session in
                UninstallSheet(session: session).environmentObject(model)
            }
    }

    private func loadingLine(_ text: String) -> some View {
        HStack(spacing: 10) {
            ScanPulse()
            Text(text).font(.copy).foregroundStyle(Palette.muted)
        }
        .padding(.vertical, 8)
    }
}

private struct ToolRow: View {
    let tool: CommandLinePackage
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ToolIcon(size: 36)
                RowText(title: tool.name, subtitle: tool.commands.isEmpty ? tool.sourceLabel : "\(tool.sourceLabel) · \(tool.commands.prefix(4).joined(separator: ", "))")
                Spacer(minLength: 8)
                if tool.isBundledWithRuntime { Tag(text: "With Node.js") }
                else if tool.isDependency { Tag(text: "Dependency") }
                RowValue(text: tool.version, muted: true).frame(maxWidth: 140, alignment: .trailing)
                RowChevron(lit: hovering)
            }
            .listRow(hovering: hovering, inset: 60)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .accessibilityLabel("\(tool.name), \(tool.source.rawValue), version \(tool.version). Review and uninstall.")
    }
}

struct ToolIcon: View {
    let size: CGFloat
    var body: some View {
        RowGlyph(symbol: "terminal", size: size)
    }
}

private struct ApplicationRow: View {
    let app: InstalledApplication
    let facts: AppInventoryOrder.Facts
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                AppIconView(path: app.url.path, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(app.name).font(.rowTitle).lineLimit(1)
                        if app.isSystem { Tag(text: "macOS") }
                    }
                    Text(metaLine).font(.captionText).foregroundStyle(Palette.muted).lineLimit(1)
                }
                .help(displayPath(app.url))
                Spacer(minLength: 8)
                Text(app.version).font(.captionText).monospacedDigit().foregroundStyle(Palette.faint).lineLimit(1)
                    .frame(maxWidth: 90, alignment: .trailing)
                RowValue(text: sizeText, muted: !isMeasured).frame(minWidth: 72, alignment: .trailing)
                RowChevron(lit: hovering)
            }
            .listRow(hovering: hovering, inset: 60)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : Motion.hover, value: hovering)
        .accessibilityLabel("\(app.name), version \(app.version). \(displayPath(app.url)). \(useText). Review and uninstall.")
        .accessibilityIdentifier("uninstaller.app.\(app.id)")
    }

    private var metaLine: String {
        [useText, facts.source, facts.vendor.map { "Team \($0)" }].compactMap { $0 }.joined(separator: " · ")
    }

    private var useText: String {
        switch facts.use {
        case .unknown: return "Use unknown"
        case .known(let date): return "Last used \(date.formatted(date: .abbreviated, time: .omitted))"
        }
    }

    private var isMeasured: Bool {
        if case .bytes = facts.size { return true }
        return false
    }

    private var sizeText: String {
        switch facts.size {
        case .notMeasured: return "—"
        case .unavailable: return "Unavailable"
        case .bytes(let count): return bytes(count)
        }
    }
}
