import Foundation

extension AvailableUpdate {
    /// Stable key for "Ignore this version": a newer version produces a different key, so it shows again.
    public var ignoreKey: String { id + "@" + available }
}

/// One selected update prepared for review, with the dependency changes its package manager may also make.
public struct UpdateReviewItem: Identifiable, Sendable {
    public var id: String { update.id }
    public let update: AvailableUpdate
    public let upgrade: PackageUpgrade
    /// Outdated packages in the same Homebrew installation that this item depends on; Homebrew may upgrade them too even if not selected.
    public let outdatedDependencies: [AvailableUpdate]
    /// The subset of outdatedDependencies the user has ignored at their current version.
    public let ignoredDependencies: [AvailableUpdate]
    /// Remaining declared dependencies (not outdated); Homebrew installs any that are missing.
    public let otherDependencies: [String]
}

public enum UpdateReview {
    /// Review rows for the selected updates, in selection order. App Store notices and unupgradable entries are skipped.
    public static func items(for selected: [AvailableUpdate], all: [AvailableUpdate], ignored: Set<String>) -> [UpdateReviewItem] {
        selected.compactMap { update in
            guard let upgrade = PackageUpgrade(update) else { return nil }
            var outdated: [AvailableUpdate] = []
            var others: [String] = []
            if update.source == .homebrew {
                for dep in update.dependencies {
                    if let found = all.first(where: { $0.source == .homebrew && $0.executable == update.executable && samePackage($0.package, dep) }) {
                        if !outdated.contains(where: { $0.id == found.id }) { outdated.append(found) }
                    } else {
                        others.append(dep)
                    }
                }
            }
            return .init(update: update, upgrade: upgrade, outdatedDependencies: outdated,
                         ignoredDependencies: outdated.filter { ignored.contains($0.ignoreKey) }, otherDependencies: others)
        }
    }

    /// Outdated dependencies across all items that are not themselves selected, de-duplicated by id, name-sorted.
    public static func extraChanges(_ items: [UpdateReviewItem]) -> [AvailableUpdate] {
        let selected = Set(items.map(\.id))
        var seen = Set<String>()
        return items.flatMap(\.outdatedDependencies)
            .filter { !selected.contains($0.id) && seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Homebrew can name a dependency with its tap ("homebrew/core/openssl@3") while the outdated entry uses the plain name.
    private static func samePackage(_ a: String, _ b: String) -> Bool {
        a == b || a.split(separator: "/").last == b.split(separator: "/").last
    }
}
