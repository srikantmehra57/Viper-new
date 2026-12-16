import Foundation

/// How the uninstaller orders apps. Unknown size and unknown use stay unknown; they are never treated as zero or unused.
public enum AppInventoryOrder {
    public enum Sort: String, CaseIterable, Sendable {
        case name = "Name"
        case size = "Size"
        case vendor = "Vendor"
        case source = "Source"
        case lastUsed = "Last used"
    }

    public enum Size: Equatable, Sendable {
        case notMeasured
        case unavailable
        case bytes(Int64)
    }

    public enum Use: Equatable, Sendable {
        case unknown
        case known(Date)
    }

    public struct Facts: Equatable, Sendable {
        public var size: Size
        public var vendor: String?
        public var source: String
        public var use: Use

        public init(size: Size, vendor: String?, source: String, use: Use) {
            self.size = size
            self.vendor = vendor
            self.source = source
            self.use = use
        }
    }

    /// Team identifier when the app is signed with one. A bundle id is not a vendor name.
    public static func vendor(of app: InstalledApplication) -> String? {
        guard let team = app.teamIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !team.isEmpty else { return nil }
        return team
    }

    /// The newest date Viper or Spotlight actually recorded. No date means unknown, not unused.
    public static func use(local: AppUsage, spotlightLastUsed: Date? = nil) -> Use {
        let dates = [local.lastActivated, local.spotlightLastUsed, spotlightLastUsed, local.recentLaunches.max()].compactMap { $0 }
        guard let latest = dates.max() else { return .unknown }
        return .known(latest)
    }

    public static func sorted(_ apps: [InstalledApplication], by sort: Sort, facts: (InstalledApplication) -> Facts) -> [InstalledApplication] {
        apps.sorted { lhs, rhs in
            let left = facts(lhs)
            let right = facts(rhs)
            switch sort {
            case .name:
                return nameOrder(lhs, rhs)
            case .size:
                switch (left.size, right.size) {
                case let (.bytes(a), .bytes(b)) where a != b: return a > b
                case (.bytes, .notMeasured), (.bytes, .unavailable): return true
                case (.notMeasured, .bytes), (.unavailable, .bytes): return false
                case (.notMeasured, .unavailable): return nameOrder(lhs, rhs)
                case (.unavailable, .notMeasured): return false
                default: return nameOrder(lhs, rhs)
                }
            case .vendor:
                switch (left.vendor, right.vendor) {
                case let (a?, b?) where a != b: return a.localizedStandardCompare(b) == .orderedAscending
                case (.some, .none): return true
                case (.none, .some): return false
                default: return nameOrder(lhs, rhs)
                }
            case .source:
                if left.source != right.source { return left.source.localizedStandardCompare(right.source) == .orderedAscending }
                return nameOrder(lhs, rhs)
            case .lastUsed:
                switch (left.use, right.use) {
                case let (.known(a), .known(b)) where a != b: return a > b
                case (.known, .unknown): return true
                case (.unknown, .known): return false
                default: return nameOrder(lhs, rhs)
                }
            }
        }
    }

    private static func nameOrder(_ lhs: InstalledApplication, _ rhs: InstalledApplication) -> Bool {
        let order = lhs.name.localizedStandardCompare(rhs.name)
        if order != .orderedSame { return order == .orderedAscending }
        return lhs.url.path < rhs.url.path
    }
}

