import Foundation

/// Outcome log for privacy permission resets (`tccutil`), appended like the install and memory journals.
public struct PrivacyJournalEntry: Codable, Identifiable, Sendable {
    public var id = UUID()
    public let date: Date
    public let appName: String
    public let bundleIdentifier: String
    public let outcome: String
    public let detail: String

    public init(date: Date = Date(), appName: String, bundleIdentifier: String, outcome: String, detail: String) {
        self.date = date
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.outcome = outcome
        self.detail = detail
    }
}

public enum PrivacyJournal {
    public static func load(from url: URL) -> [PrivacyJournalEntry] {
        guard let data = try? Data(contentsOf: url),
              let entries = try? InstallJournal.decoder.decode([PrivacyJournalEntry].self, from: data) else { return [] }
        return entries
    }

    /// Keeps the newest entries only so the journal stays small.
    @discardableResult
    public static func append(_ entry: PrivacyJournalEntry, to url: URL, limit: Int = 200) throws -> [PrivacyJournalEntry] {
        let entries = Array((try JournalStore.existingArray(PrivacyJournalEntry.self, from: url) + [entry]).suffix(limit))
        try InstallJournal.write(entries, to: url)
        return entries
    }
}
