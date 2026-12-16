import Foundation

/// One read-only check inside Scan my Mac. Findings from these checks are reviewed; none of them changes the Mac.
public enum MacScanCheck: String, CaseIterable, Sendable, Identifiable {
    case storage, junk, leftovers, updates, system

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .storage: return "Storage"
        case .junk: return "Junk"
        case .leftovers: return "Leftovers"
        case .updates: return "Updates"
        case .system: return "System health"
        }
    }
}

/// Where one Scan my Mac check stands. A failed or cancelled check does not decide the others.
public enum MacScanPhase: Equatable, Sendable {
    case waiting
    case running
    case finished
    case failed(String)
    case cancelled(String)

    public var isSettled: Bool {
        switch self {
        case .finished, .failed, .cancelled: return true
        case .waiting, .running: return false
        }
    }

    /// Shown with the review when this check did not finish. A running check is progress, not a coverage gap.
    public var unfinishedReason: String? {
        switch self {
        case .waiting: return "This check has not started."
        case .running, .finished: return nil
        case .failed(let reason), .cancelled(let reason): return reason
        }
    }
}

/// One file that junk or leftovers can offer for a later, separate review. The same path is stored once.
public struct MacScanItem: Equatable, Sendable, Identifiable {
    public let path: String
    public var id: String { path }
    public let name: String
    public let bytes: Int64
    /// Checks that reported this path, in `MacScanCheck.allCases` order. Storage is included only when it matched a cleanup path.
    public let foundBy: [MacScanCheck]
    public let reason: String
}

public struct MacScanNote: Equatable, Sendable, Identifiable {
    public let id: String
    public let check: MacScanCheck
    public let text: String
}

public struct MacScanConcern: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let detail: String
}

/// The combined review. It authorizes nothing: cleanup and updates still start from their own reviewed plans.
public struct MacScanReview: Equatable, Sendable {
    public let phases: [MacScanCheck: MacScanPhase]
    public let items: [MacScanItem]
    public let notes: [MacScanNote]
    public let confirmedUpdates: Int
    public let failedUpdateChecks: Int
    public let catalogNotices: Int
    public let appsNotCovered: Int
    public let updaterNotices: Int
    public let systemConcerns: [MacScanConcern]
    /// Largest files that are not already in the cleanup total. They are not added to `reclaimableBytes`.
    public let storageOnlyCount: Int
    public let storageOnlyBytes: Int64
    /// Largest files whose path was already counted as junk or leftovers.
    public let matchedStorageFiles: Int

    public var reclaimableBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    public var overlapCount: Int { items.filter { $0.foundBy.count > 1 }.count }
    public var everyCheckSettled: Bool {
        MacScanCheck.allCases.allSatisfy { phases[$0]?.isSettled == true }
    }
    /// Every check finished. Coverage notes can still describe folders that could not be read.
    public var everyCheckFinished: Bool {
        MacScanCheck.allCases.allSatisfy { if case .finished = phases[$0] { return true } else { return false } }
    }
}

/// Folds the five checks into one review and counts each path once.
public enum MacScanConsolidator {
    public struct SourceItem: Equatable, Sendable {
        public var path: String
        public var name: String
        public var bytes: Int64
        public var reason: String

        public init(path: String, name: String, bytes: Int64, reason: String) {
            self.path = path
            self.name = name
            self.bytes = bytes
            self.reason = reason
        }
    }

    public struct CleanupSlice: Equatable, Sendable {
        public var items: [SourceItem]
        public var unavailable: [String]
        public var kept: Int
        public var inventoryIncomplete: Bool

        public init(items: [SourceItem], unavailable: [String], kept: Int, inventoryIncomplete: Bool) {
            self.items = items
            self.unavailable = unavailable
            self.kept = kept
            self.inventoryIncomplete = inventoryIncomplete
        }
    }

    public struct StorageSlice: Equatable, Sendable {
        public var root: String
        public var fileCount: Int
        public var allocatedBytes: Int64
        public var largestFiles: [SourceItem]
        public var unreadableCount: Int
        public var skippedCloudItems: Int
        public var omittedVolumes: Int
        public var hasLimitedCoverage: Bool

        public init(root: String, fileCount: Int, allocatedBytes: Int64, largestFiles: [SourceItem], unreadableCount: Int, skippedCloudItems: Int, omittedVolumes: Int, hasLimitedCoverage: Bool) {
            self.root = root
            self.fileCount = fileCount
            self.allocatedBytes = allocatedBytes
            self.largestFiles = largestFiles
            self.unreadableCount = unreadableCount
            self.skippedCloudItems = skippedCloudItems
            self.omittedVolumes = omittedVolumes
            self.hasLimitedCoverage = hasLimitedCoverage
        }
    }

    public struct UpdateSlice: Equatable, Sendable {
        public var confirmed: Int
        public var failedChecks: Int
        public var catalogNotices: Int
        public var notCovered: Int
        public var updaterNotices: Int

        public init(confirmed: Int, failedChecks: Int, catalogNotices: Int, notCovered: Int, updaterNotices: Int = 0) {
            self.confirmed = confirmed
            self.failedChecks = failedChecks
            self.catalogNotices = catalogNotices
            self.notCovered = notCovered
            self.updaterNotices = updaterNotices
        }
    }

    public struct SystemSlice: Equatable, Sendable {
        public var concerns: [MacScanConcern]
        public var missing: [String]
        public var checkedSignals: Int

        public init(concerns: [MacScanConcern], missing: [String], checkedSignals: Int) {
            self.concerns = concerns
            self.missing = missing
            self.checkedSignals = checkedSignals
        }
    }

    /// Same file written two ways (`/tmp/a/../Cache` and `/tmp/Cache`) counts once. Symlinks are not resolved.
    public static func pathKey(_ path: String) -> String {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        guard standardized.count > 1, standardized.hasSuffix("/") else { return standardized }
        return String(standardized.dropLast())
    }

    public static func cleanupSlice(_ report: CleanupReport) -> CleanupSlice {
        .init(items: report.items.map { .init(path: $0.url.path, name: $0.url.lastPathComponent, bytes: $0.size ?? 0, reason: $0.reason) },
              unavailable: report.unavailable, kept: report.kept.count, inventoryIncomplete: report.inventoryIncomplete)
    }

    public static func storageSlice(_ result: ScanResult) -> StorageSlice {
        .init(root: result.root.path, fileCount: result.files, allocatedBytes: result.allocatedBytes,
              largestFiles: result.largestFiles.map { .init(path: $0.url.path, name: $0.url.lastPathComponent, bytes: $0.allocatedBytes, reason: $0.category.rawValue) },
              unreadableCount: result.unreadableCount, skippedCloudItems: result.skippedCloudItems, omittedVolumes: result.omittedVolumes,
              hasLimitedCoverage: result.hasLimitedCoverage)
    }

    public static func updateSlice(_ report: UpdateReport) -> UpdateSlice {
        .init(confirmed: report.updates.count, failedChecks: report.failedTargets.count, catalogNotices: report.catalogNotices.count, notCovered: report.notCovered.count, updaterNotices: report.updaterNotices.count)
    }

    public static func systemSlice(_ snapshot: SystemSnapshot) -> SystemSlice {
        .init(concerns: SystemHealth.concerns(snapshot).map { .init(id: $0.id, title: $0.title, detail: $0.detail) },
              missing: SystemHealth.missingReadings(snapshot), checkedSignals: SystemHealth.checkedSignals(snapshot))
    }

    public static func review(phases: [MacScanCheck: MacScanPhase], storage: StorageSlice? = nil, junk: CleanupSlice? = nil, leftovers: CleanupSlice? = nil, updates: UpdateSlice? = nil, system: SystemSlice? = nil) -> MacScanReview {
        var resolved: [MacScanCheck: MacScanPhase] = [:]
        for check in MacScanCheck.allCases { resolved[check] = phases[check] ?? .waiting }
        var notes: [MacScanNote] = []
        func note(_ check: MacScanCheck, _ text: String) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            notes.append(.init(id: "\(check.rawValue)-\(notes.count)", check: check, text: trimmed))
        }
        for check in MacScanCheck.allCases {
            if let reason = resolved[check]?.unfinishedReason { note(check, reason) }
        }

        struct Accumulator {
            var path: String
            var name: String
            var bytes: Int64
            var foundBy: [MacScanCheck]
            var reason: String
        }
        var found: [String: Accumulator] = [:]
        func merge(_ item: SourceItem, _ check: MacScanCheck) {
            guard !item.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let key = pathKey(item.path)
            guard !key.isEmpty else { return }
            let bytes = max(0, item.bytes)
            let name = item.name.isEmpty ? URL(fileURLWithPath: key).lastPathComponent : item.name
            if var existing = found[key] {
                if bytes > existing.bytes { existing.bytes = bytes }
                if !existing.foundBy.contains(check) { existing.foundBy.append(check) }
                if existing.reason.isEmpty { existing.reason = item.reason }
                found[key] = existing
            } else {
                found[key] = Accumulator(path: key, name: name, bytes: bytes, foundBy: [check], reason: item.reason)
            }
        }
        func describeCleanup(_ slice: CleanupSlice, _ check: MacScanCheck, includeItems: Bool) {
            if includeItems { for item in slice.items { merge(item, check) } }
            if !slice.unavailable.isEmpty {
                note(check, "\(slice.unavailable.count) location\(slice.unavailable.count == 1 ? "" : "s") could not be read.")
            }
            if slice.kept > 0 {
                let verb = slice.kept == 1 ? "was" : "were"
                let pronoun = slice.kept == 1 ? "is" : "are"
                note(check, "\(slice.kept) item\(slice.kept == 1 ? "" : "s") \(verb) kept and \(pronoun) not part of the review total.")
            }
        }

        if case .finished = resolved[.junk], let junk {
            describeCleanup(junk, .junk, includeItems: true)
        }
        if case .finished = resolved[.leftovers], let leftovers {
            if leftovers.inventoryIncomplete {
                note(.leftovers, "App ownership could not be fully checked. Possible leftovers stay out of this total until the application folders can be read.")
                describeCleanup(leftovers, .leftovers, includeItems: false)
            } else {
                describeCleanup(leftovers, .leftovers, includeItems: true)
            }
        }

        var storageOnlyCount = 0
        var storageOnlyBytes: Int64 = 0
        var matchedStorageFiles = 0
        var storageSeen: Set<String> = []
        if case .finished = resolved[.storage], let storage {
            for file in storage.largestFiles {
                guard !file.path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let key = pathKey(file.path)
                guard !key.isEmpty, storageSeen.insert(key).inserted else { continue }
                if found[key] != nil {
                    matchedStorageFiles += 1
                    merge(file, .storage)
                } else {
                    storageOnlyCount += 1
                    storageOnlyBytes += max(0, file.bytes)
                }
            }
            if storage.hasLimitedCoverage {
                note(.storage, "Storage coverage is incomplete: \(storage.unreadableCount) unreadable, \(storage.skippedCloudItems) cloud-only, \(storage.omittedVolumes) on another volume. Totals include only what could be read.")
            }
        }

        var confirmed = 0
        var failedUpdateChecks = 0
        var catalogNotices = 0
        var appsNotCovered = 0
        var updaterNotices = 0
        if let updates, let phase = resolved[.updates], phase.isSettled {
            confirmed = max(0, updates.confirmed)
            failedUpdateChecks = max(0, updates.failedChecks)
            catalogNotices = max(0, updates.catalogNotices)
            appsNotCovered = max(0, updates.notCovered)
            updaterNotices = max(0, updates.updaterNotices)
            if failedUpdateChecks > 0 {
                note(.updates, "\(failedUpdateChecks) update source\(failedUpdateChecks == 1 ? "" : "s") could not be checked. Their status is unknown.")
            }
            if appsNotCovered > 0 {
                note(.updates, "\(appsNotCovered) app\(appsNotCovered == 1 ? "" : "s") are outside the Homebrew, npm, and App Store checks.")
            }
        }

        var concerns: [MacScanConcern] = []
        if case .finished = resolved[.system], let system {
            concerns = system.concerns
            if system.checkedSignals == 0 {
                note(.system, "System health signals could not be confirmed from this reading.")
            }
            if !system.missing.isEmpty {
                note(.system, "Unavailable: \(system.missing.joined(separator: ", ")).")
            }
        }

        let items = found.values.map { value in
            MacScanItem(path: value.path, name: value.name, bytes: value.bytes,
                        foundBy: MacScanCheck.allCases.filter { value.foundBy.contains($0) }, reason: value.reason)
        }.sorted { lhs, rhs in
            lhs.bytes == rhs.bytes ? lhs.path < rhs.path : lhs.bytes > rhs.bytes
        }
        return MacScanReview(phases: resolved, items: items, notes: notes, confirmedUpdates: confirmed, failedUpdateChecks: failedUpdateChecks,
                             catalogNotices: catalogNotices, appsNotCovered: appsNotCovered, updaterNotices: updaterNotices, systemConcerns: concerns,
                             storageOnlyCount: storageOnlyCount, storageOnlyBytes: storageOnlyBytes, matchedStorageFiles: matchedStorageFiles)
    }
}
