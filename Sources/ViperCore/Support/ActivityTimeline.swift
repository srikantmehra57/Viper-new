import Foundation

/// One recorded Viper action. Built only from journals. Package installs, updates, and quits cannot be rolled back.
public struct ActivityEvent: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case install = "Install"
        case update = "Update"
        case removal = "Removal"
        case memory = "Memory"
        case privacy = "Privacy"
        case interrupted = "Interrupted"
    }
    public enum Tone: String, Sendable {
        case succeeded = "Succeeded"
        case failed = "Failed"
        case partial = "Partial"
        case interrupted = "Interrupted"
        case restored = "Put back"
    }
    /// A Trash copy Viper recorded. Absent unless that copy’s path was saved and nothing later records a put-back.
    public struct Restore: Equatable, Sendable {
        public let originalPath: String
        public let trashPath: String
        public let identity: FileIdentity?
    }

    public let id: String
    public let date: Date
    public let title: String
    public let kind: Kind
    public let tone: Tone
    public let outcome: String
    public let detail: String
    public let log: String
    public let restore: Restore?
    /// Always false for installs, updates, memory stops, and permission-style actions. Removal can still be put back only through `restore`.
    public let canRollBack: Bool

    public init(id: String, date: Date, title: String, kind: Kind, tone: Tone, outcome: String, detail: String, log: String, restore: Restore?, canRollBack: Bool = false) {
        self.id = id
        self.date = date
        self.title = title
        self.kind = kind
        self.tone = tone
        self.outcome = outcome
        self.detail = detail
        self.log = log
        self.restore = restore
        self.canRollBack = canRollBack
    }
}

public enum ActivityFilter: String, CaseIterable, Sendable {
    case all = "All"
    case failed = "Failed"
    case interrupted = "Interrupted"
    case restorable = "Can put back"
}

public enum ActivityTimeline {
    public typealias Event = ActivityEvent

    public static func events(installs: [InstallJournalEntry], removals: [RemovalJournalEntry], memory: [MemoryJournalEntry],
                              privacy: [PrivacyJournalEntry] = [],
                              unfinishedRemovals: [RemovalTransaction] = [], unfinishedPackages: [PackageOperation] = []) -> [ActivityEvent] {
        let restoredKeys = matchedPutBackRemovals(removals: removals, transactions: unfinishedRemovals)
        var events = installs.map(installEvent)
            + removals.flatMap { removalEvents($0, restoredKeys: restoredKeys) }
            + memory.map(memoryEvent)
            + privacy.map(privacyEvent)
        events += unfinishedRemovals.filter { $0.state == .inProgress }.flatMap { transactionEvents($0, restoredKeys: restoredKeys) }
        events += unfinishedPackages.filter { !$0.unfinished.isEmpty }.map(packageEvent)
        return events.sorted { lhs, rhs in
            lhs.date == rhs.date ? lhs.id < rhs.id : lhs.date > rhs.date
        }
    }

    public static func matching(_ events: [ActivityEvent], query: String, filter: ActivityFilter) -> [ActivityEvent] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return events.filter { event in
            switch filter {
            case .all: break
            case .failed: if event.tone != .failed && event.tone != .partial { return false }
            case .interrupted: if event.tone != .interrupted { return false }
            case .restorable: if event.restore == nil { return false }
            }
            guard !text.isEmpty else { return true }
            return [event.title, event.outcome, event.detail, event.log, event.kind.rawValue].contains { $0.localizedCaseInsensitiveContains(text) }
        }
    }

    /// A text export. When `redactPaths` is true, absolute and home-relative paths are replaced and are not recoverable from the text.
    public static func exportText(_ events: [ActivityEvent], redactPaths: Bool) -> String {
        let lines = events.map { event -> String in
            let title = redactPaths && event.title.contains("/") ? "[path]" : event.title
            var line = "\(event.date.formatted(date: .abbreviated, time: .shortened)) · \(event.kind.rawValue) · \(title) · \(event.outcome)"
            // A path can contain spaces, quotes and line breaks. Omit the whole
            // field when its boundaries cannot be distinguished from prose.
            for field in [event.detail, event.log] where !field.isEmpty {
                line += " · " + (redactPaths && field.contains("/") ? "[path]" : field)
            }
            if event.restore != nil { line += " · A Trash copy was recorded" }
            if !event.canRollBack && event.restore == nil && (event.kind == .install || event.kind == .update || event.kind == .memory || event.kind == .privacy) {
                line += " · Cannot be rolled back"
            }
            return redactPaths ? redacted(line) : line
        }
        return lines.joined(separator: "\n")
    }

    public static func redacted(_ text: String) -> String {
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            if text[index] == "/" || (text[index] == "~" && text.index(after: index) < text.endIndex && text[text.index(after: index)] == "/") {
                var end = index
                while end < text.endIndex, !text[end].isWhitespace, text[end] != "\"", text[end] != "'" {
                    end = text.index(after: end)
                }
                result += "[path]"
                index = end
            } else {
                result.append(text[index])
                index = text.index(after: index)
            }
        }
        return result
    }

    private static func installEvent(_ entry: InstallJournalEntry) -> ActivityEvent {
        let update = entry.appID.hasPrefix("update:")
        let tone: ActivityEvent.Tone
        switch entry.outcome {
        case "Installed", "Updated", "Already installed", "Already current", "Already up to date": tone = .succeeded
        case "Interrupted", "Cancelled": tone = .interrupted
        case "Failed": tone = .failed
        default: tone = entry.outcome.localizedCaseInsensitiveContains("fail") ? .failed : .partial
        }
        let detail = entry.source + (entry.version.map { " · " + $0 } ?? "")
        let note = update || entry.source == "Homebrew" || entry.source == "npm"
            ? "Viper cannot undo a package install or update."
            : "Viper cannot roll this back."
        return ActivityEvent(id: "install:" + entry.id.uuidString, date: entry.date, title: entry.appName,
                             kind: update ? .update : .install, tone: tone, outcome: entry.outcome,
                             detail: detail, log: [entry.detail, entry.package, note].filter { !$0.isEmpty }.joined(separator: "\n"),
                             restore: nil, canRollBack: false)
    }

    private static func removalEvents(_ entry: RemovalJournalEntry, restoredKeys: Set<RemovalKey>) -> [ActivityEvent] {
        entry.items.enumerated().map { index, item in
            let tone = removalTone(item.outcome)
            let eventID = "removal:\(entry.id.uuidString):\(index)"
            let restore = restoreTarget(eventID: eventID, path: item.path, trash: item.trashPath, identity: item.trashIdentity, outcome: item.outcome, restoredKeys: restoredKeys)
            return ActivityEvent(id: eventID, date: entry.date,
                                 title: URL(fileURLWithPath: item.path).lastPathComponent, kind: .removal, tone: tone,
                                 outcome: item.outcome, detail: entry.name,
                                 log: [item.detail, item.path].filter { !$0.isEmpty }.joined(separator: "\n"),
                                 restore: restore, canRollBack: false)
        }
    }

    private static func memoryEvent(_ entry: MemoryJournalEntry) -> ActivityEvent {
        let failed = entry.outcome.localizedCaseInsensitiveContains("fail")
        return ActivityEvent(id: "memory:" + entry.id.uuidString, date: entry.date, title: entry.name, kind: .memory,
                             tone: failed ? .failed : .succeeded, outcome: entry.forced ? "Force quit" : entry.outcome,
                             detail: "Quitting stops it now. It can open again later.",
                             log: entry.path, restore: nil, canRollBack: false)
    }

    private static func privacyEvent(_ entry: PrivacyJournalEntry) -> ActivityEvent {
        let succeeded = entry.outcome == "Reset"
        return ActivityEvent(id: "privacy:" + entry.id.uuidString, date: entry.date, title: entry.appName, kind: .privacy,
                             tone: succeeded ? .succeeded : .failed, outcome: entry.outcome,
                             detail: entry.bundleIdentifier,
                             log: [entry.detail, "Viper cannot roll back a permission reset."].filter { !$0.isEmpty }.joined(separator: "\n"),
                             restore: nil, canRollBack: false)
    }

    private static func transactionEvents(_ transaction: RemovalTransaction, restoredKeys: Set<RemovalKey>) -> [ActivityEvent] {
        var events = [ActivityEvent(id: "transaction:" + transaction.id.uuidString, date: transaction.updatedAt, title: transaction.name,
                                    kind: .interrupted, tone: .interrupted, outcome: "Interrupted",
                                    detail: "\(transaction.targets.filter { $0.outcome != nil }.count) of \(transaction.targets.count) items have an outcome. This removal was not finalized.",
                                    log: "Check the Trash and the recorded paths before trying again. A package update cannot be rolled back from this record.",
                                    restore: nil, canRollBack: false)]
        for (index, target) in transaction.targets.enumerated() {
            let eventID = "transaction-item:\(transaction.id.uuidString):\(index)"
            guard let restore = restoreTarget(eventID: eventID, path: target.path, trash: target.trashPath, identity: target.trashIdentity, outcome: target.outcome ?? "", restoredKeys: restoredKeys) else { continue }
            events.append(ActivityEvent(id: eventID, date: transaction.updatedAt,
                                        title: URL(fileURLWithPath: target.path).lastPathComponent, kind: .removal, tone: .succeeded,
                                        outcome: "Removed", detail: transaction.name + " · interrupted removal",
                                        log: target.path, restore: restore, canRollBack: false))
        }
        return events
    }

    private static func packageEvent(_ operation: PackageOperation) -> ActivityEvent {
        let names = operation.unfinished.map(\.name).joined(separator: ", ")
        return ActivityEvent(id: "package:" + operation.id.uuidString, date: operation.updatedAt, title: operation.kind == .update ? "Update interrupted" : "Install interrupted",
                             kind: .interrupted, tone: .interrupted, outcome: "Interrupted",
                             detail: names.isEmpty ? "A package operation did not finish." : names,
                             log: "Viper cannot undo a package install or update. Review what finished before running it again.",
                             restore: nil, canRollBack: false)
    }

    private static func removalTone(_ outcome: String) -> ActivityEvent.Tone {
        switch outcome {
        case "Removed": return .succeeded
        case "Put back": return .restored
        case "Failed": return .failed
        case "Skipped": return .partial
        default: return .partial
        }
    }

    private struct RemovalKey: Hashable {
        let eventID: String
    }

    private struct RemovalOccurrence {
        let eventID: String
        let path: String
        let trashPath: String
        let date: Date
    }

    private struct PutBackOccurrence {
        let path: String
        let trashPath: String?
        let date: Date
    }

    private static func restoreTarget(eventID: String, path: String, trash: String?, identity: FileIdentity?, outcome: String, restoredKeys: Set<RemovalKey>) -> ActivityEvent.Restore? {
        guard outcome == "Removed", let trash, !trash.isEmpty, trash != path,
              !restoredKeys.contains(RemovalKey(eventID: eventID)) else { return nil }
        return .init(originalPath: path, trashPath: trash, identity: identity)
    }

    /// Pairs each put-back record with the most recent unmatched removal of that path/trash copy at or before the put-back timestamp,
    /// so re-deleting the same path later keeps its own "Put back" option.
    private static func matchedPutBackRemovals(removals: [RemovalJournalEntry], transactions: [RemovalTransaction]) -> Set<RemovalKey> {
        var removalOccurrences: [RemovalOccurrence] = []
        var putBacks: [PutBackOccurrence] = []
        for entry in removals {
            for (index, item) in entry.items.enumerated() {
                if item.outcome == "Removed", let trash = item.trashPath, !trash.isEmpty, trash != item.path {
                    removalOccurrences.append(.init(eventID: "removal:\(entry.id.uuidString):\(index)", path: item.path, trashPath: trash, date: entry.date))
                } else if item.outcome == "Put back" {
                    putBacks.append(.init(path: item.path, trashPath: item.trashPath, date: entry.date))
                }
            }
        }
        for transaction in transactions {
            for (index, target) in transaction.targets.enumerated() {
                if transaction.state == .inProgress, target.outcome == "Removed",
                   let trash = target.trashPath, !trash.isEmpty, trash != target.path {
                    removalOccurrences.append(.init(eventID: "transaction-item:\(transaction.id.uuidString):\(index)", path: target.path, trashPath: trash, date: transaction.updatedAt))
                } else if transaction.state == .completed, target.outcome == "Put back" {
                    putBacks.append(.init(path: target.path, trashPath: target.trashPath, date: transaction.updatedAt))
                }
            }
        }
        removalOccurrences.sort { $0.date == $1.date ? $0.eventID < $1.eventID : $0.date < $1.date }
        putBacks.sort { $0.date < $1.date }
        var consumed = Set<RemovalKey>()
        for putBack in putBacks {
            let match = removalOccurrences.last { occurrence in
                guard !consumed.contains(RemovalKey(eventID: occurrence.eventID)),
                      occurrence.path == putBack.path,
                      occurrence.date <= putBack.date else { return false }
                if let trash = putBack.trashPath, !trash.isEmpty {
                    return occurrence.trashPath == trash
                }
                return true
            }
            if let match {
                consumed.insert(RemovalKey(eventID: match.eventID))
            }
        }
        return consumed
    }
}
