import Foundation

/// The last completed update check, small enough to keep between launches so Overview can show it.
public struct UpdateCheckSummary: Codable, Sendable, Equatable {
    public let checkedAt: Date
    /// Homebrew and npm updates, excluding versions the user has ignored.
    public let confirmedUpdates: Int
    public let catalogNotices: Int
    public let failedChecks: Int

    public init(checkedAt: Date, confirmedUpdates: Int, catalogNotices: Int, failedChecks: Int) {
        self.checkedAt = checkedAt
        self.confirmedUpdates = max(0, confirmedUpdates)
        self.catalogNotices = max(0, catalogNotices)
        self.failedChecks = max(0, failedChecks)
    }

    public init(report: UpdateReport, ignored: Set<String>) {
        checkedAt = report.checkedAt
        confirmedUpdates = report.updates.filter { PackageUpgrade($0) != nil && !ignored.contains($0.ignoreKey) }.count
        catalogNotices = report.catalogNotices.count
        failedChecks = report.failedTargets.count
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: url, options: [.atomic])
    }

    public static func load(from url: URL) -> Self? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Self.self, from: data)
    }
}
