import Foundation

/// A finite, hand-picked registry of palette actions: opening an existing tool or starting one of
/// its read-only checks. There are no custom commands — every entry dispatches to the same code
/// its page uses, so review gates and busy rules apply exactly as they do on screen.
enum QuickTool: String, CaseIterable, Identifiable {
    case overview = "open.overview", system = "open.system", storage = "open.storage", uninstaller = "open.uninstaller"
    case junk = "open.junk", leftovers = "open.leftovers", memory = "open.memory", updates = "open.updates"
    case privacy = "open.privacy", discover = "open.discover", settings = "open.settings"
    case scanMac = "scan.mac", scanFolder = "scan.folder", scanJunk = "scan.junk", scanLeftovers = "scan.leftovers"
    case checkUpdates = "check.updates", refreshSystem = "check.system"

    var id: String { rawValue }

    /// The page an "Open …" tool lands on; nil for actions that start work.
    var destination: Page? {
        switch self {
        case .overview: return .overview
        case .system: return .system
        case .storage: return .storage
        case .uninstaller: return .uninstaller
        case .junk, .leftovers: return .leftovers
        case .memory: return .memory
        case .updates: return .updates
        case .privacy: return .privacy
        case .discover: return .discover
        case .settings: return .settings
        default: return nil
        }
    }

    var isOpenAction: Bool { destination != nil }

    var title: String {
        switch self {
        case .overview: return "Open Smart Care"
        case .system: return "Open Health"
        case .storage: return "Open Files"
        case .uninstaller: return "Open Uninstaller"
        case .junk: return "Open Junk"
        case .leftovers: return "Open Leftovers"
        case .memory: return "Open Speed"
        case .updates: return "Open Updates"
        case .privacy: return "Open Privacy"
        case .discover: return "Open app catalog"
        case .settings: return "Open Settings"
        case .scanMac: return "Scan my Mac"
        case .scanFolder: return "Scan selected folder"
        case .scanJunk: return "Scan junk files"
        case .scanLeftovers: return "Scan app leftovers"
        case .checkUpdates: return "Check for updates"
        case .refreshSystem: return "Refresh system reading"
        }
    }

    var icon: String {
        switch self {
        case .overview: return Page.overview.navigationSymbol
        case .system: return Page.system.navigationSymbol
        case .storage: return Page.storage.navigationSymbol
        case .uninstaller: return Page.uninstaller.navigationSymbol
        case .junk, .leftovers: return "tray"
        case .memory: return Page.memory.navigationSymbol
        case .updates: return "arrow.down.circle"
        case .privacy: return Page.privacy.navigationSymbol
        case .discover: return "plus.app"
        case .settings: return "gearshape"
        case .scanMac: return "magnifyingglass"
        case .scanFolder: return "folder.badge.magnifyingglass"
        case .scanJunk: return "archivebox"
        case .scanLeftovers: return "tray.and.arrow.down"
        case .checkUpdates: return "arrow.clockwise"
        case .refreshSystem: return "waveform.path.ecg"
        }
    }

    /// What the action does; the sheet may show richer, contextual wording instead.
    var detail: String {
        switch self {
        case .overview: return "See the Mac's health and unfinished work at a glance."
        case .system: return "Battery, pressure, and hardware at a glance."
        case .storage: return "Browse what takes space in a scanned folder."
        case .uninstaller: return "Choosing an app leads to a review — nothing is removed."
        case .junk: return "Review caches and logs Viper can clean."
        case .leftovers: return "Review files left behind by removed apps."
        case .memory: return "What's using memory and starting at login."
        case .updates: return "Review confirmed updates from the last check."
        case .privacy: return "Review app permissions Viper can report on."
        case .discover: return "Install apps from the catalog after review."
        case .settings: return "Safety mode, folders, and update sources."
        case .scanMac: return "Runs every check and gathers one review. Nothing changes."
        case .scanFolder: return "Measure what's inside the selected folder."
        case .scanJunk: return "Find caches and logs that are safe to review. Nothing is deleted."
        case .scanLeftovers: return "Find files left behind by removed apps. Nothing is deleted."
        case .checkUpdates: return "Contacts enabled sources; software is not updated."
        case .refreshSystem: return "Take a fresh read of hardware and health."
        }
    }

    /// Extra words the search matches, so intent like "brew" or "login" finds the right tool.
    var keywords: String {
        switch self {
        case .overview: return "overview dashboard home glance summary growth unfinished"
        case .system: return "system health battery hardware cpu memory pressure uptime snapshot"
        case .storage: return "storage files folders disk space size biggest capacity large old duplicates"
        case .uninstaller: return "uninstall remove delete apps applications clean trash"
        case .junk: return "cache logs temporary junk clean trash"
        case .leftovers: return "leftovers orphan residue removed apps clean"
        case .memory: return "memory ram processes login items background startup launch quit"
        case .updates: return "homebrew brew npm package upgrade outdated sparkle app store"
        case .privacy: return "permissions camera microphone location access tcc"
        case .discover: return "get apps discover install catalog new app brew cask download"
        case .settings: return "preferences safety read-only theme options"
        case .scanMac: return "all checks full scan everything review"
        case .scanFolder: return "scan disk space storage measure analyze folder"
        case .scanJunk: return "scan caches logs clean"
        case .scanLeftovers: return "scan leftovers orphan clean"
        case .checkUpdates: return "check homebrew brew npm outdated new version refresh"
        case .refreshSystem: return "read snapshot hardware battery refresh"
        }
    }

    /// Keeps known ids once, in the order they first appeared; unknown and repeated ids are dropped.
    static func sanitizedPins(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { QuickTool(rawValue: $0) != nil && seen.insert($0).inserted }
    }
}
