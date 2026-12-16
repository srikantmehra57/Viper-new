import SwiftUI
import ViperCore

/// Read-only login and background inventory. Changes stay in System Settings.
struct StartupSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""

    var body: some View {
        let state = model.startupItems
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Login and background items", detail: state.report.map { "\($0.items.count)" }) {
                if state.loading {
                    Button("Cancel") { model.cancelStartupItems() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                        .accessibilityIdentifier("startup.cancel")
                } else {
                    Button(state.report == nil ? "Check" : "Refresh") { model.loadStartupItems() }
                        .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                        .accessibilityIdentifier("startup.load")
                }
                Button("Open Login Items") { model.openLoginItemSettings() }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .accessibilityIdentifier("startup.settings")
            }
            if state.loading {
                HStack(spacing: 10) {
                    ScanPulse()
                    Text("Reading launch agents and login items…").font(.copy).foregroundStyle(Palette.muted)
                }
                .padding(.horizontal, 4).padding(.vertical, 6)
            }
            if let message = state.message, !state.loading {
                NoticeLine(text: message, color: Palette.blue)
            }
            if let report = state.report, !state.loading {
                coverage(report)
                if report.items.isEmpty {
                    EmptyPanel(icon: "power", title: "Nothing opens at login", detail: "No launch agents or daemons were found in your Library or this Mac’s Library.")
                } else {
                    if report.items.count > 6 {
                        SearchField(placeholder: "Search label, owner, or path", text: $search)
                    }
                    let shown = filtered(report.items)
                    if shown.isEmpty {
                        EmptyPanel(icon: "magnifyingglass", title: "No matching items", detail: "Try another search term or clear your search.")
                    } else {
                        ListCard {
                            LazyVStack(spacing: 0) {
                                ForEach(shown) { item in row(item) }
                            }
                        }
                    }
                }
            } else if !state.loading && state.report == nil {
                Footnote(text: "Look reads LaunchAgents, LaunchDaemons, and System Settings Login Items when macOS allows it. Viper will not disable an item from here.")
            }
            Footnote(text: "This list is read-only. A login item or launch agent can reopen an app you quit at the next login; turn items off in System Settings.")
        }
        .onAppear { if model.startupItems.report == nil { model.loadStartupItems() } }
    }

    private func coverage(_ report: StartupReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !report.statusKnown {
                NoticeLine(text: "launchd’s user agent list couldn’t be read, so launch agent status stays unknown unless its plist says it is disabled.")
                    .accessibilityIdentifier("startup.statusUnknown")
            }
            if !report.systemStatusKnown {
                NoticeLine(text: "launchd’s system daemon list couldn’t be read, so launch daemon status stays unknown unless its plist says it is disabled.")
            }
            if !report.loginItemsKnown {
                Footnote(text: "Only LaunchAgents and LaunchDaemons are listed. macOS didn’t provide System Login Items; open Login Items settings to review them.")
            }
            if report.bounded {
                Footnote(text: "Only the first \(StartupInventory.itemLimit.formatted()) items are shown.")
            }
            if !report.unavailable.isEmpty {
                NoticeLine(text: "\(report.unavailable.count) location\(report.unavailable.count == 1 ? "" : "s") couldn’t be read.")
            }
        }
    }

    private func filtered(_ items: [StartupItem]) -> [StartupItem] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return items }
        return items.filter {
            $0.label.localizedCaseInsensitiveContains(query)
                || ($0.owner?.localizedCaseInsensitiveContains(query) ?? false)
                || $0.location.localizedCaseInsensitiveContains(query)
        }
    }

    private func row(_ item: StartupItem) -> some View {
        HStack(alignment: .center, spacing: 12) {
            RowGlyph(symbol: item.kind == .loginItem ? "person.crop.circle" : "gearshape.2", size: 28)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.label).font(.rowTitle).lineLimit(1).truncationMode(.middle)
                    if item.systemProtected { Tag(text: "macOS") }
                }
                Text((item.owner.map { $0 } ?? "Owner unknown") + " · \(item.kind.rawValue) · \(item.origin.rawValue)")
                    .font(.captionText)
                    .foregroundStyle(item.owner == nil ? Palette.yellow : Palette.muted)
                    .lineLimit(1)
                    .accessibilityIdentifier("startup.owner.\(item.label)")
                Text(detail(item)).font(.smallText).foregroundStyle(Palette.faint).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Circle().fill(statusColor(item.status)).frame(width: 6, height: 6)
                Text(item.status.rawValue).font(.captionText).foregroundStyle(Palette.muted)
            }
            if !item.location.isEmpty {
                Button { model.reveal(URL(fileURLWithPath: item.location)) } label: { Image(systemName: "arrow.up.right.square") }
                    .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).help(item.location)
                    .accessibilityLabel("Reveal \(item.label) in Finder")
            }
        }
        .listRow(inset: 56)
    }

    private func detail(_ item: StartupItem) -> String {
        var parts: [String] = []
        if let program = item.program { parts.append("Runs \(URL(fileURLWithPath: program).lastPathComponent)") }
        else if item.kind != .loginItem { parts.append("Program not recorded") }
        if item.kind == .loginItem {
            parts.append("Managed in System Settings → Login Items")
            return parts.joined(separator: " · ")
        }
        switch item.runAtLoad {
        case true: parts.append("opens at login")
        case false: parts.append("does not open at login")
        case nil: parts.append("login start not recorded")
        }
        switch item.keepAlive {
        case true: parts.append("launchd may start it again")
        case false: parts.append("not set to restart")
        case nil: parts.append("restart rule not recorded")
        }
        return parts.joined(separator: " · ")
    }

    private func statusColor(_ status: StartupItem.Status) -> Color {
        switch status {
        case .loaded: return Palette.mint
        case .notLoaded: return Palette.muted
        case .disabled: return Palette.peach
        case .unknown: return Palette.yellow
        }
    }
}
