import Foundation

/// How much one scanned folder grew between two scans of the same root.
public struct FolderGrowth: Identifiable, Sendable, Equatable {
    public var id: String { path }
    public let name: String
    public let path: String
    /// nil when it wasn't in the previous top list.
    public let previousBytes: Int64?
    public let currentBytes: Int64
    /// Exact when previousBytes != nil, otherwise a lower bound.
    public let growth: Int64
    public var isLowerBound: Bool { previousBytes == nil }

    public init(name: String, path: String, previousBytes: Int64?, currentBytes: Int64, growth: Int64) {
        self.name = name
        self.path = path
        self.previousBytes = previousBytes
        self.currentBytes = currentBytes
        self.growth = growth
    }
}

public enum StorageGrowth {
    /// Only growth at least this large is surfaced.
    public static let threshold: Int64 = 100_000_000

    /// nil when the scans aren't comparable (different roots, or previous not older than current).
    public static func compare(previous: StoredScanSummary, current: StoredScanSummary, listLimit: Int = 12) -> [FolderGrowth]? {
        guard previous.root == current.root, previous.completedAt < current.completedAt else { return nil }
        let before = Dictionary(previous.largestFolders.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        // With a full list, an unlisted folder was no bigger than the smallest listed one.
        let floor = previous.largestFolders.count >= listLimit ? previous.largestFolders.map(\.allocatedBytes).min() : nil
        var grown: [FolderGrowth] = []
        for folder in current.largestFolders {
            if let earlier = before[folder.path] {
                let growth = folder.allocatedBytes - earlier.allocatedBytes
                guard growth >= threshold else { continue }
                grown.append(.init(name: folder.name, path: folder.path, previousBytes: earlier.allocatedBytes, currentBytes: folder.allocatedBytes, growth: growth))
            } else {
                // With a shorter list the folder simply wasn't there or was empty, so growth is at least its whole size.
                let growth = folder.allocatedBytes - (floor ?? 0)
                guard growth >= threshold else { continue }
                grown.append(.init(name: folder.name, path: folder.path, previousBytes: nil, currentBytes: folder.allocatedBytes, growth: growth))
            }
        }
        return grown.sorted { $0.growth == $1.growth ? $0.path < $1.path : $0.growth > $1.growth }
    }

    /// True when either side skipped items, so growth numbers may miss part of a folder.
    public static func comparisonIsIncomplete(previous: StoredScanSummary, current: StoredScanSummary) -> Bool {
        previous.hasLimitedCoverage || current.hasLimitedCoverage
    }
}
