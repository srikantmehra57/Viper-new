import SwiftUI
import ViperCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var confirmingReset = false
    private var unfinishedTransactions: [RemovalTransaction] { model.unfinishedRemovalTransactions }
    private enum Pane: String, CaseIterable { case general = "General", files = "Files", updates = "Updates", activity = "Activity" }
    @State private var pane = Pane.general

    var body: some View {
        PageHeading("Settings", subtitle: "Safety, scan folders, update sources, and recent activity.") {
            Tag(text: model.settings.allowReviewedChanges ? "Reviewed changes allowed" : "Read-only",
                color: model.settings.allowReviewedChanges ? Palette.blue : Palette.slate)
        }
        SegmentedTabs(options: Pane.allCases, title: \.rawValue, selection: $pane)
        recovery
        switch pane {
        case .general: general
        case .files: files
        case .updates: updates
        case .activity: ActivitySection()
        }
    }

    @ViewBuilder private var recovery: some View {
        if !model.settings.preservedJournals.isEmpty {
            SettingsGroup("A journal needs review",
                          footnote: "Viper couldn’t read a journal, so it saved a copy and won’t change files until you mark it reviewed.") {
                ForEach(model.settings.preservedJournals.sorted(), id: \.self) { path in
                    SettingRow(URL(fileURLWithPath: path).lastPathComponent) {
                        Button("Reveal") { model.reveal(URL(fileURLWithPath: path)) }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    }
                }
                SettingRow("Done checking?") {
                    Button("Mark as reviewed") { model.markPreservedJournalsReviewed() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                }
            }
        }
        if !unfinishedTransactions.isEmpty {
            SettingsGroup("Interrupted removal",
                          footnote: "\(unfinishedTransactions.count) removal plan\(unfinishedTransactions.count == 1 ? " was" : "s were") not finalized. Viper or the Mac may have stopped mid-operation. Check the recorded paths and the Trash before retrying.") {
                ForEach(unfinishedTransactions.prefix(3)) { transaction in
                    SettingRow(transaction.name,
                               detail: "\(transaction.targets.filter { $0.outcome != nil }.count) of \(transaction.targets.count) recorded · \(transaction.updatedAt.formatted(date: .abbreviated, time: .shortened))") {
                        Button("Dismiss") { model.dismissUnfinishedRemovalTransaction(transaction.id) }
                            .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                            .help("Records this interrupted removal in Activity and clears this notice.")
                            .accessibilityIdentifier("settings.dismissInterruptedRemoval.\(transaction.id.uuidString)")
                    }
                }
                SettingRow("Recovery") {
                    Button("Reveal journal") { model.reveal(AppPaths.removalTransactions) }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    Button("Open Trash") { model.openTrash() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                }
            }
        }
    }

    @ViewBuilder private var general: some View {
        SettingsGroup("Reviewed changes", footnote: "Automatic selection covers only rebuildable caches, logs and temporary files. You always choose preferences, app data and items with warnings.") {
            SettingRow("Cleaning, updates and app changes", detail: model.settings.allowReviewedChanges ? "You choose what to run." : "Viper asks for permission before making changes.", symbol: "checkmark.shield") {
                if model.settings.allowReviewedChanges {
                    Button("Turn off") { model.settings.allowReviewedChanges = false }
                        .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                } else {
                    Button("Allow…") { model.withChangeConsent {} }
                        .buttonStyle(ViperButtonStyle(.primary, compact: true))
                }
            }
            SwitchRow("Select recommended items after a scan", isOn: $model.settings.preselectRebuildableItems)
        }
        SettingsGroup("Access") {
            SettingRow("Full Disk Access",
                       detail: model.fullDiskAccess == true
                       ? "Granted. Viper can read protected folders such as Mail when you scan them."
                       : "Some protected folders can’t be read. Scans still work; unreadable items are counted and skipped.") {
                Tag(text: model.fullDiskAccess == true ? "Granted" : (model.fullDiskAccess == false ? "Not granted" : "Checking"),
                    color: model.fullDiskAccess == true ? Palette.mint : Palette.yellow)
                Button("Open…") { model.openSettings("com.apple.preference.security?Privacy_AllFiles") }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
            }
        }
        SettingsGroup("App behavior", footnote: "No scans or update checks run automatically.") {
            SwitchRow("Show Viper in the menu bar", isOn: $model.settings.showMenuBar)
            SwitchRow("Quit when the last window closes", isOn: $model.settings.quitOnClose)
            SettingRow("Reset all settings", detail: "Folders, exclusions, safety mode, and update sources return to their defaults.") {
                Button("Reset…") { confirmingReset = true }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .disabled(model.operations.blocker(for: .resetSettings) != nil)
            }
        }
        .confirmationDialog("Reset all settings?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Reset settings") { model.resetSettings() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everything on this page returns to its default. File-changing actions switch back to read-only. Removal history is kept.")
        }
    }

    @ViewBuilder private var files: some View {
        SettingsGroup("Scan folders", footnote: "Higher limits make search and filtering more useful but keep more file details in memory until the next scan.") {
            ForEach(model.settings.scanFolders, id: \.self) { path in
                let inUse = model.selectedFolder.path == path
                SettingRow(URL(fileURLWithPath: path).lastPathComponent, detail: displayPath(URL(fileURLWithPath: path)), symbol: "folder") {
                    if inUse {
                        Tag(text: "In use", color: Palette.mint)
                    } else {
                        Button("Use") { model.selectFolder(URL(fileURLWithPath: path)) }
                            .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(model.scanning)
                    }
                    Button { model.removeFolder(path, exclusion: false) } label: { Image(systemName: "minus") }
                        .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).help("Remove from saved folders").accessibilityLabel("Remove \(path) from saved folders").disabled(model.scanning)
                }
            }
            SettingRow(model.settings.scanFolders.isEmpty ? "No saved folders" : "Saved scan folders", detail: "Each scan covers one folder and its contents.") {
                Button { model.addFolder(exclusion: false) } label: { Label("Add folder", systemImage: "plus") }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(model.scanning)
            }
            SwitchRow("Include hidden files", isOn: $model.settings.includeHiddenFiles).disabled(model.scanning)
            SettingRow("Largest files kept per scan") {
                ViperSelect(title: "Largest files retained", selection: $model.settings.storageResultLimit,
                            options: [("100", 100), ("500", 500), ("1,000", 1_000)]).frame(width: 110).disabled(model.scanning)
            }
        }
        SettingsGroup("Excluded folders", footnote: "Scans skip these folders. Removing an entry only changes this list; it never removes files.") {
            ForEach(model.settings.excludedFolders, id: \.self) { path in
                SettingRow(URL(fileURLWithPath: path).lastPathComponent, detail: displayPath(URL(fileURLWithPath: path)), symbol: "eye.slash") {
                    Button { model.removeFolder(path, exclusion: true) } label: { Image(systemName: "minus") }
                        .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).accessibilityLabel("Remove exclusion \(path)").disabled(model.scanning)
                }
            }
            SettingRow(model.settings.excludedFolders.isEmpty ? "No folders excluded" : "\(model.settings.excludedFolders.count) excluded") {
                Button { model.addFolder(exclusion: true) } label: { Label("Add exclusion", systemImage: "plus") }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(model.scanning)
            }
        }
        SettingsGroup("Kept files", footnote: "Kept files stay on disk and aren’t offered for cleanup until you remove them here.") {
            ForEach(model.settings.keptFiles, id: \.self) { path in
                SettingRow(URL(fileURLWithPath: path).lastPathComponent, detail: displayPath(URL(fileURLWithPath: path)), symbol: "pin") {
                    Button { model.releaseKeptFile(path) } label: { Image(systemName: "minus") }
                        .buttonStyle(ViperButtonStyle(.secondary, symbolOnly: true)).accessibilityLabel("Stop keeping \(path)").disabled(model.storageCleanup.working)
                }
            }
            SettingRow(model.settings.keptFiles.isEmpty ? "No files kept" : "\(model.settings.keptFiles.count) kept") {
                Button("Clear all") { model.resetKeptFiles() }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .disabled(model.settings.keptFiles.isEmpty || model.storageCleanup.working)
                    .accessibilityIdentifier("settings.clearKeptFiles")
            }
        }
    }

    @ViewBuilder private var updates: some View {
        if let environment = model.installEnvironment, environment.npm.count > 1 {
            SettingsGroup("Command-line installs", footnote: "Viper uses the npm that Terminal runs by default, so tools work where you use them. Change this only if you manage several Node.js versions.") {
                SettingRow("npm tools install into") {
                    ViperSelect(title: "npm runtime", selection: Binding(get: { model.npmRuntime?.id ?? "" }, set: { model.npmRuntimeID = $0 }),
                                options: environment.npm.map { ($0.location + ($0.isTerminalDefault == true ? "  ·  Terminal default" : ""), $0.id) }).frame(width: 320)
                }.disabled(model.installing)
            }
        }
        SettingsGroup("Update sources", footnote: "Checking contacts only the sources turned on. Homebrew refreshes its package list, npm asks its registry, and App Store app names are sent to Apple’s public catalog. Nothing is updated by checking.") {
            SwitchRow("Homebrew apps and tools", isOn: $model.settings.checkHomebrew)
            SwitchRow("Global npm tools", isOn: $model.settings.checkNpm)
            SwitchRow("App Store catalog notices", isOn: $model.settings.checkAppStore)
            SwitchRow("App updater feeds", isOn: $model.settings.checkAppUpdaters)
        }
    }
}

/// A titled group of settings rows with optional fine print underneath, like System Settings.
struct SettingsGroup<Content: View>: View {
    let title: String
    var footnote: String?
    @ViewBuilder var content: Content

    init(_ title: String, footnote: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footnote = footnote
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title)
            ListCard { content }
            if let footnote { Footnote(text: footnote) }
        }
    }
}

/// A settings row: label and optional detail on the left, controls on the right.
struct SettingRow<Trailing: View>: View {
    let title: String
    var detail: String?
    var symbol: String?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, detail: String? = nil, symbol: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            if let symbol { RowGlyph(symbol: symbol, size: 28) }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.rowTitle).lineLimit(1).truncationMode(.middle)
                if let detail {
                    Text(detail).font(.captionText).foregroundStyle(Palette.muted)
                        .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                }
            }
            .help(detail ?? title)
            Spacer(minLength: 12)
            HStack(spacing: 8) { trailing }
        }
        .frame(minHeight: 26)
        .listRow()
    }
}

/// A settings row whose whole control is an on/off switch.
struct SwitchRow: View {
    @Environment(\.flatLayout) private var flatLayout
    let title: String
    @Binding var isOn: Bool
    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        self._isOn = isOn
    }
    var body: some View {
        HStack {
            Text(title).font(.rowTitle)
            Spacer()
            if flatLayout {
                // AppKit switches have no ImageRenderer representation.
                Capsule().fill(isOn ? Palette.action : Palette.lineStrong)
                    .frame(width: 36, height: 21)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 17, height: 17).padding(2)
                    }
            } else {
                Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch)
            }
        }
        .frame(minHeight: 26)
        .listRow()
    }
}
