import Foundation
import AppKit
import ViperCore

/// Palette behavior: matching, pinning, contextual wording, and dispatch. Nothing here starts
/// work directly — perform routes to the same methods the pages call.
extension AppModel {
    /// Pinned tools in stored order; the settings decode has already dropped unknown ids.
    var pinnedQuickTools: [QuickTool] { settings.pinnedQuickTools.compactMap(QuickTool.init(rawValue:)) }

    func toggleQuickToolPin(_ tool: QuickTool) {
        if settings.pinnedQuickTools.contains(tool.id) {
            settings.pinnedQuickTools.removeAll { $0 == tool.id }
        } else {
            settings.pinnedQuickTools = QuickTool.sanitizedPins(settings.pinnedQuickTools + [tool.id])
        }
    }

    /// Every search term (whitespace-separated) must match the title, detail, or keywords.
    /// An empty search lists favorites first, then the rest of the registry — no duplicates.
    func matchingQuickTools(_ query: String) -> [QuickTool] {
        let terms = query.split(whereSeparator: \.isWhitespace).map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
        guard !terms.isEmpty else {
            let pinned = pinnedQuickTools
            return pinned + QuickTool.allCases.filter { !pinned.contains($0) }
        }
        return QuickTool.allCases.filter { tool in
            let haystack = "\(tool.title) \(tool.detail) \(tool.keywords)".folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            return terms.allSatisfy { haystack.contains($0) }
        }
    }

    /// What the row shows under the title; contextual for tools whose state matters.
    func quickToolDetail(_ tool: QuickTool) -> String {
        switch tool {
        case .scanFolder:
            return "Measure what's inside \(abbreviatedFolderPath(selectedFolder.path))."
        case .updates:
            if checkingUpdates { return "A check is running right now." }
            if let report = updateReport {
                let ready = openUpdateCount
                return "Opens the results checked \(Self.relative(report.checkedAt)); \(ready) ready to review."
            }
            if let summary = updateSummary {
                return "Opens a saved check from \(Self.relative(summary.checkedAt)). Packages may have changed since."
            }
            return "Opens Updates. Nothing has been checked yet."
        case .uninstaller:
            return "Choosing an app leads to a review — nothing is removed."
        case .checkUpdates:
            return "Contacts enabled sources; software is not updated until you review."
        default:
            return tool.detail
        }
    }

    /// Why the action can't run now, worded like the page's own notices. nil means it can run.
    func quickToolUnavailableReason(_ tool: QuickTool) -> String? {
        switch tool {
        case .scanMac:
            if smartCare.phase == .running { return "Wait for Smart Care to finish." }
            return macScan.isRunning ? "Scan my Mac is already running. You can cancel any check without stopping the others." : nil
        case .scanFolder:
            if let blocker = operations.blocker(for: .storageScan) { return "Wait for \(blocker.activityName) to finish first." }
            if !settings.scanFolders.contains(selectedFolder.path) { return "Choose a folder before scanning. You can manage saved locations in Settings." }
            if settings.excludedFolders.contains(where: { selectedFolder.path == $0 || selectedFolder.path.hasPrefix($0 + "/") }) {
                return "This folder is excluded in Settings. Remove that exclusion or choose another folder."
            }
            return nil
        case .scanJunk:
            return junk.loading || junk.working ? "Junk is already being scanned." : nil
        case .scanLeftovers:
            return leftovers.loading || leftovers.working ? "Leftovers is already being scanned." : nil
        case .checkUpdates:
            if let blocker = operations.blocker(for: .updateCheck) { return "Wait for \(blocker.activityName) to finish first." }
            if !(settings.checkHomebrew || settings.checkNpm || settings.checkAppStore || settings.checkAppUpdaters) {
                return "Enable at least one update source in Settings."
            }
            return nil
        case .refreshSystem:
            return systemReadTask != nil || operations.blocker(for: .systemCheck) != nil ? "A system reading is already running." : nil
        default:
            return nil
        }
    }

    /// Shortens the selected folder for the row: ~ only for home itself or its descendants —
    /// a sibling merely sharing the name prefix (~/DocumentsX) stays literal.
    private func abbreviatedFolderPath(_ path: String) -> String {
        let home = AppEnvironment.current.homeDirectory.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// Runs the action. Returns false — with a notice and without touching the palette — when the
    /// action is unavailable. An accepted tool owns dismissing the palette before it navigates or
    /// starts work, so a dispatched scan never runs behind the sheet.
    @discardableResult
    func performQuickTool(_ tool: QuickTool) -> Bool {
        if let reason = quickToolUnavailableReason(tool) {
            notice = reason
            return false
        }
        showingQuickTools = false
        switch tool {
        case .junk:
            requestedCleanupTab = .junk
            reveal(.leftovers)
        case .leftovers:
            requestedCleanupTab = .leftovers
            reveal(.leftovers)
        case .scanMac:
            setDetails(.overview, expanded: false)
            startSmartCare()
        case .scanFolder:
            page = .storage
            startScan()
        case .scanJunk:
            requestedCleanupTab = .junk
            reveal(.leftovers)
            scanCleanup(.junk)
        case .scanLeftovers:
            requestedCleanupTab = .leftovers
            reveal(.leftovers)
            scanCleanup(.leftovers)
        case .checkUpdates:
            page = .updates
            checkUpdates()
        case .refreshSystem:
            page = .system
            refreshSystem()
        default:
            if let destination = tool.destination { page = destination }
        }
        return true
    }

    /// The palette refuses to displace a sheet or alert already attached to the main window —
    /// a review in progress must be answered, not covered.
    func openQuickTools() {
        guard !showingQuickTools else { return }
        if NSApplication.shared.windows.contains(where: { $0.attachedSheet != nil }) { return }
        showingQuickTools = true
    }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    static func relative(_ date: Date) -> String { relativeFormatter.localizedString(for: date, relativeTo: Date()) }
}
