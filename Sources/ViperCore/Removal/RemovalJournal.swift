import Foundation

public struct RemovalJournalEntry: Codable, Identifiable, Sendable {
    public struct Item: Codable, Sendable {
        public let path: String
        public let kind: String
        public let outcome: String
        public let trashPath: String?
        public let trashIdentity: FileIdentity?
        public let detail: String

        public init(path: String, kind: String, outcome: String, trashPath: String?, detail: String, trashIdentity: FileIdentity? = nil) {
            self.path = path
            self.kind = kind
            self.outcome = outcome
            self.trashPath = trashPath
            self.trashIdentity = trashIdentity
            self.detail = detail
        }
    }
    public var id = UUID()
    public let date: Date
    public let name: String
    public let items: [Item]

    public init(date: Date = Date(), name: String, items: [Item]) {
        self.date = date
        self.name = name
        self.items = items
    }

    public init(date: Date = Date(), name: String, outcomes: [RemovalOutcome]) {
        self.date = date
        self.name = name
        items = outcomes.map { outcome in
            switch outcome.result {
            case .removed(let trash): return .init(path: outcome.item.url.path, kind: outcome.item.kind.rawValue, outcome: outcome.restored ? "Put back" : "Removed", trashPath: trash?.path, detail: "", trashIdentity: outcome.trashIdentity)
            case .skipped(let reason): return .init(path: outcome.item.url.path, kind: outcome.item.kind.rawValue, outcome: "Skipped", trashPath: nil, detail: reason)
            case .failed(let reason): return .init(path: outcome.item.url.path, kind: outcome.item.kind.rawValue, outcome: "Failed", trashPath: nil, detail: reason)
            }
        }
    }
}

public enum RemovalJournal {
    public static func load(from url: URL) -> [RemovalJournalEntry] {
        guard let data = try? Data(contentsOf: url), let entries = try? InstallJournal.decoder.decode([RemovalJournalEntry].self, from: data) else { return [] }
        return entries
    }

    public static func append(_ entry: RemovalJournalEntry, to url: URL, limit: Int = 100) throws {
        let entries = try JournalStore.existingArray(RemovalJournalEntry.self, from: url)
        guard !entries.contains(where: { $0.id == entry.id }) else { return }
        try InstallJournal.write(Array((entries + [entry]).suffix(limit)), to: url)
    }
}

/// A write-ahead record of exactly what Viper intends to change and what happened to each item.
public struct RemovalTransaction: Codable, Identifiable, Sendable {
    public enum State: String, Codable, Equatable, Sendable { case inProgress, completed }
    public struct Target: Codable, Sendable {
        public let path: String
        public let kind: String
        public let identity: FileIdentity?
        public var outcome: String?
        public var trashPath: String?
        public var trashIdentity: FileIdentity?
        public var detail: String?
    }

    public let id: UUID
    public let createdAt: Date
    public var updatedAt: Date
    public let name: String
    public var state: State
    public var targets: [Target]

    public init(name: String, items: [RemovalItem], now: Date = Date()) {
        id = UUID()
        createdAt = now
        updatedAt = now
        self.name = name
        state = .inProgress
        targets = items.map { .init(path: $0.url.path, kind: $0.kind.rawValue, identity: $0.identity, outcome: nil, trashPath: nil, detail: nil) }
    }
}

public enum RemovalTransactionJournal {
    public static func load(from url: URL) -> [RemovalTransaction] {
        guard let data = try? Data(contentsOf: url),
              let entries = try? InstallJournal.decoder.decode([RemovalTransaction].self, from: data) else { return [] }
        return entries
    }

    static func write(_ transaction: RemovalTransaction, to url: URL, limit: Int = 100) throws {
        var entries = try JournalStore.existingArray(RemovalTransaction.self, from: url)
        if let index = entries.firstIndex(where: { $0.id == transaction.id }) { entries[index] = transaction }
        else { entries.append(transaction) }
        try InstallJournal.write(trimmed(entries, limit: limit), to: url)
    }

    /// Drops the oldest completed records first. An in-progress plan is never evicted.
    static func trimmed(_ entries: [RemovalTransaction], limit: Int) -> [RemovalTransaction] {
        guard entries.count > limit else { return entries }
        let inProgress = entries.filter { $0.state == .inProgress }
        let completed = entries.filter { $0.state != .inProgress }
        let keptCompleted = Set(completed.suffix(max(0, limit - inProgress.count)).map(\.id))
        let keptProgress = Set(inProgress.map(\.id))
        return entries.filter { keptProgress.contains($0.id) || keptCompleted.contains($0.id) }
    }
}

public actor RemovalTransactionRecorder {
    private let url: URL
    private var transaction: RemovalTransaction
    private var recordingFailed = false

    public init(name: String, items: [RemovalItem], url: URL) throws {
        self.url = url
        transaction = RemovalTransaction(name: name, items: items)
        try RemovalTransactionJournal.write(transaction, to: url)
    }

    public func record(_ outcome: RemovalOutcome) throws {
        guard let index = transaction.targets.firstIndex(where: { $0.path == outcome.item.url.path }) else { return }
        switch outcome.result {
        case .removed(let trashURL):
            transaction.targets[index].outcome = "Removed"
            transaction.targets[index].trashPath = trashURL?.path
            transaction.targets[index].trashIdentity = outcome.trashIdentity
            transaction.targets[index].detail = nil
        case .skipped(let reason):
            transaction.targets[index].outcome = "Skipped"
            transaction.targets[index].detail = reason
        case .failed(let reason):
            transaction.targets[index].outcome = "Failed"
            transaction.targets[index].detail = reason
        }
        transaction.updatedAt = Date()
        do { try RemovalTransactionJournal.write(transaction, to: url) }
        catch { recordingFailed = true; throw error }
    }

    public func complete(history: URL? = nil) throws {
        guard !recordingFailed, transaction.targets.allSatisfy({ $0.outcome != nil }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if let history {
            // A failed append leaves the plan recoverable. The shared ID also
            // identifies a committed entry if we stop before the final write.
            var entry = RemovalJournalEntry(name: transaction.name, items: transaction.targets.map {
                .init(path: $0.path, kind: $0.kind, outcome: $0.outcome ?? "Interrupted",
                      trashPath: $0.trashPath, detail: $0.detail ?? "", trashIdentity: $0.trashIdentity)
            })
            entry.id = transaction.id
            try RemovalJournal.append(entry, to: history)
        }
        transaction.state = .completed
        transaction.updatedAt = Date()
        try RemovalTransactionJournal.write(transaction, to: url)
    }
}
