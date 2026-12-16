import Foundation

/// A write-ahead record of one install or update batch: what Viper intends to run and how far it got.
/// Written before the queue starts, so a crash or forced quit can be reported and verified afterwards.
public struct PackageOperation: Codable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case install, update }
    public enum ItemState: String, Codable, Sendable { case pending, started, finished, cancelled }

    public struct Item: Codable, Identifiable, Sendable {
        /// update: AvailableUpdate.id; install: InstallQueueItem.id.uuidString.
        public let id: String
        public let name: String
        public let request: PackageRequest
        /// Updates only: the version installed when the update was reviewed.
        public let fromVersion: String?
        /// The reviewed target version (install reviewedVersion / update toVersion).
        public let toVersion: String?
        public let registryURL: URL?
        /// Installs only: the catalog entry this item came from.
        public let catalogEntryID: String?
        public var state: ItemState = .pending
        /// Short outcome text once finished or cancelled.
        public var outcome: String?
        public var startedAt: Date?

        public init(id: String, name: String, request: PackageRequest, fromVersion: String? = nil, toVersion: String? = nil,
                    registryURL: URL? = nil, catalogEntryID: String? = nil) {
            self.id = id
            self.name = name
            self.request = request
            self.fromVersion = fromVersion
            self.toVersion = toVersion
            self.registryURL = registryURL
            self.catalogEntryID = catalogEntryID
        }
    }

    public let id: UUID
    public let kind: Kind
    public let createdAt: Date
    public var updatedAt: Date
    public var items: [Item]
    /// True once the user has dismissed the recovery notice.
    public var acknowledged = false
    public var isSettled: Bool { items.allSatisfy { $0.state == .finished || $0.state == .cancelled } }
    /// Items that may need recovery: never started, or started without a recorded outcome.
    public var unfinished: [Item] { items.filter { $0.state == .pending || $0.state == .started } }

    public init(id: UUID = UUID(), kind: Kind, items: [Item], createdAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.updatedAt = createdAt
        self.items = items
    }
}

extension PackageOperation.Item {
    /// nil when the update can't be expressed as a reviewed request (App Store, invalid name or version).
    public init?(update: AvailableUpdate) {
        guard let upgrade = PackageUpgrade(update) else { return nil }
        let method: InstallMethod = upgrade.kind == .npm ? .npm : (upgrade.kind == .cask ? .homebrewCask : .homebrewFormula)
        guard let request = PackageRequest(method: method, package: upgrade.package, runtime: upgrade.runtime, registryURL: upgrade.registryURL) else { return nil }
        self.init(id: update.id, name: update.name, request: request, fromVersion: upgrade.fromVersion,
                  toVersion: upgrade.toVersion, registryURL: upgrade.registryURL, catalogEntryID: nil)
    }

    public init(installID: UUID, entryID: String, name: String, request: PackageRequest, reviewedVersion: String?, registryURL: URL?) {
        self.init(id: installID.uuidString, name: name, request: request, fromVersion: nil,
                  toVersion: reviewedVersion, registryURL: registryURL, catalogEntryID: entryID)
    }
}

public enum PackageOperationJournal {
    public static func load(from url: URL) -> [PackageOperation] {
        guard let data = try? Data(contentsOf: url),
              let operations = try? InstallJournal.decoder.decode([PackageOperation].self, from: data) else { return [] }
        return operations
    }

    public static func write(_ operation: PackageOperation, to url: URL, limit: Int = 100) throws {
        var operations = try JournalStore.existingArray(PackageOperation.self, from: url)
        if let index = operations.firstIndex(where: { $0.id == operation.id }) { operations[index] = operation }
        else { operations.append(operation) }
        try InstallJournal.write(trimmed(operations, limit: limit), to: url)
    }

    /// Drops the oldest settled records first. An unsettled, unacknowledged operation is never evicted.
    static func trimmed(_ operations: [PackageOperation], limit: Int) -> [PackageOperation] {
        guard operations.count > limit else { return operations }
        let open = operations.filter { !$0.isSettled && !$0.acknowledged }
        let closed = operations.filter { $0.isSettled || $0.acknowledged }
        let keptClosed = Set(closed.suffix(max(0, limit - open.count)).map(\.id))
        let keptOpen = Set(open.map(\.id))
        return operations.filter { keptOpen.contains($0.id) || keptClosed.contains($0.id) }
    }

    /// Operations a previous run left unsettled and the user hasn't dismissed.
    public static func interrupted(_ operations: [PackageOperation]) -> [PackageOperation] {
        operations.filter { !$0.isSettled && !$0.acknowledged }
    }
}

public enum RecoveryStatus: Equatable, Sendable {
    /// Installed (install) or at the reviewed version (update).
    case completed(String)
    /// Current version, or nil when the package isn't installed or can't be read.
    case notCompleted(String?)
    /// Verification couldn't decide, e.g. the package manager is no longer at that path.
    case unknown(String)
}

public enum PackageOperationRecovery {
    /// Pure decision, unit-tested.
    public static func status(kind: PackageOperation.Kind, item: PackageOperation.Item, currentVersion: String?, runtimeExists: Bool) -> RecoveryStatus {
        guard runtimeExists else {
            return .unknown("\(item.request.runtime.manager.rawValue) is no longer at \(item.request.runtime.executable.path).")
        }
        switch kind {
        case .install:
            return currentVersion.map { .completed($0) } ?? .notCompleted(nil)
        case .update:
            guard let reviewed = item.toVersion else { return .unknown("The reviewed version wasn’t recorded.") }
            // Homebrew can list several installed versions ("1.0, 1.1"); versionMatches treats a comma list as a match.
            if let currentVersion, PackageProvider.versionMatches(reviewed, currentVersion) { return .completed(reviewed) }
            return .notCompleted(currentVersion)
        }
    }

    /// Read-only: asks the package manager what is installed now and checks the runtime still exists.
    public static func verify(kind: PackageOperation.Kind, item: PackageOperation.Item) async -> RecoveryStatus {
        let exists = FileManager.default.isExecutableFile(atPath: item.request.runtime.executable.path)
        let current = exists ? await PackageProvider.installedVersion(item.request) : nil
        return status(kind: kind, item: item, currentVersion: current, runtimeExists: exists)
    }
}
