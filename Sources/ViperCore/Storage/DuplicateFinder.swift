import CryptoKit
import Foundation

public struct DuplicateProgress: Sendable, Equatable {
    public enum Phase: String, Sendable { case grouping, hashing }
    public var phase: Phase
    public var filesSeen: Int
    public var candidates: Int
    public var hashed: Int
    public var currentPath: String
}

public struct DuplicateFile: Identifiable, Equatable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let logicalBytes: Int64
    public let allocatedBytes: Int64
    public let identity: FileIdentity
    public let modified: Date?
    public let digest: String
    /// The copy Viper keeps. It cannot be removed from this review.
    public let retained: Bool
    /// The user asked Storage to keep this path. It is not offered for removal.
    public let kept: Bool
}

public struct DuplicateGroup: Identifiable, Equatable, Sendable {
    public var id: String { digest }
    public let digest: String
    public let files: [DuplicateFile]

    public var extras: [DuplicateFile] { files.filter { !$0.retained && !$0.kept } }
    /// Allocated size of the extra copies. Shared APFS clones may free less than this when one copy is removed.
    public var reclaimableBytes: Int64 { extras.reduce(0) { $0 + $1.allocatedBytes } }
}

public struct DuplicateReport: Equatable, Sendable {
    public let root: URL
    public let completedAt: Date
    public let groups: [DuplicateGroup]
    public let filesSeen: Int
    public let filesHashed: Int
    public let skippedHardLinks: Int
    public let skippedCloudItems: Int
    public let skippedLinks: Int
    public let unreadableCount: Int
    public let omittedVolumes: Int
    /// True when the search stopped remembering new sizes or extra copies so memory stayed bounded.
    public let bounded: Bool

    public var reclaimableBytes: Int64 { groups.reduce(0) { $0 + $1.reclaimableBytes } }
    public var hasLimitedCoverage: Bool { unreadableCount > 0 || skippedCloudItems > 0 || omittedVolumes > 0 }

    public init(root: URL, completedAt: Date, groups: [DuplicateGroup], filesSeen: Int, filesHashed: Int,
                skippedHardLinks: Int, skippedCloudItems: Int, skippedLinks: Int, unreadableCount: Int,
                omittedVolumes: Int = 0, bounded: Bool) {
        self.root = root
        self.completedAt = completedAt
        self.groups = groups
        self.filesSeen = filesSeen
        self.filesHashed = filesHashed
        self.skippedHardLinks = skippedHardLinks
        self.skippedCloudItems = skippedCloudItems
        self.skippedLinks = skippedLinks
        self.unreadableCount = unreadableCount
        self.omittedVolumes = omittedVolumes
        self.bounded = bounded
    }

    public func file(_ id: String) -> DuplicateFile? {
        groups.lazy.flatMap(\.files).first { $0.id == id }
    }
}

public enum DuplicateHasher {
    /// Reads the file in chunks. Returns nil when the byte count does not match `expectedBytes`.
    public static func digest(of url: URL, expectedBytes: Int64) throws -> String? {
        guard expectedBytes > 0 else { return nil }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var read: Int64 = 0
        while true {
            try Task.checkCancellation()
            guard let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty else { break }
            read += Int64(chunk.count)
            if read > expectedBytes { return nil }
            hasher.update(data: chunk)
        }
        guard read == expectedBytes else { return nil }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Exact copies only. Equal sizes are grouped first, then hashed. Hard links and cloud-only files are not copies.
public enum DuplicateFinder {
    public static let defaultCandidateLimit = 20_000
    public static let defaultFilesPerSize = 40

    public static func find(
        root input: URL,
        excluding excludedFolders: [URL] = [],
        includeHiddenFiles: Bool = true,
        kept keptPaths: Set<String> = [],
        candidateLimit: Int = defaultCandidateLimit,
        filesPerSize: Int = defaultFilesPerSize,
        onProgress: @Sendable (DuplicateProgress) async -> Void = { _ in }
    ) async throws -> DuplicateReport {
        try Task.checkCancellation()
        let input = input.standardizedFileURL
        let rootValues = try input.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        let root = URL(fileURLWithPath: StorageScanner.canonicalPath(of: input))
        var rootInfo = stat()
        guard lstat(root.path, &rootInfo) == 0 else { throw CocoaError(.fileReadNoPermission) }

        let errors = EnumerationErrors()
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
        ]
        guard let iterator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys), options: includeHiddenFiles ? [] : [.skipsHiddenFiles],
            errorHandler: { _, _ in errors.count += 1; return true }
        ) else { throw CocoaError(.fileReadNoPermission) }

        let excluded = excludedFolders.map { StorageScanner.canonicalPath(of: $0.standardizedFileURL) }
        let kept = Set(keptPaths.map { StorageScanner.canonicalPath(of: URL(fileURLWithPath: $0).standardizedFileURL) })
        var candidates = DuplicateCandidates(limit: candidateLimit, perSize: filesPerSize)
        var inodes = Set<Inode>()
        var seen = 0
        var hardLinks = 0
        var cloud = 0
        var links = 0
        var unreadable = 0
        var volumes = 0
        var lastUpdate = ContinuousClock.now

        while true {
            try Task.checkCancellation()
            guard let url = iterator.nextObject() as? URL else { break }
            if excluded.contains(where: { url.path == $0 || url.path.hasPrefix($0 + "/") }) {
                iterator.skipDescendants()
                continue
            }
            let values: URLResourceValues
            do { values = try url.resourceValues(forKeys: keys) }
            catch { unreadable += 1; continue }
            if values.isSymbolicLink == true {
                links += 1
                iterator.skipDescendants()
                continue
            }
            if values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus == .notDownloaded {
                cloud += 1
                iterator.skipDescendants()
                continue
            }
            var info = stat()
            guard lstat(url.path, &info) == 0 else { unreadable += 1; continue }
            if (info.st_mode & S_IFMT) == S_IFLNK {
                links += 1
                iterator.skipDescendants()
                continue
            }
            if info.st_dev != rootInfo.st_dev {
                volumes += 1
                iterator.skipDescendants()
                continue
            }
            guard (info.st_mode & S_IFMT) == S_IFREG else { continue }
            seen += 1
            let logical = Int64(info.st_size)
            guard logical > 0 else { continue }
            let inode = Inode(device: UInt64(UInt32(bitPattern: info.st_dev)), inode: UInt64(info.st_ino))
            guard info.st_nlink == 1 || inodes.insert(inode).inserted else {
                hardLinks += 1
                continue
            }
            let identity = FileIdentity.snapshot(info)
            let record = Record(url: url, logical: logical, allocated: max(0, Int64(info.st_blocks) * 512),
                                identity: identity, modified: identity.modificationDate)
            candidates.insert(record)
            if lastUpdate.duration(to: .now) >= .milliseconds(150) {
                await onProgress(DuplicateProgress(phase: .grouping, filesSeen: seen, candidates: candidates.bucketRecordCount, hashed: 0, currentPath: url.path))
                lastUpdate = .now
            }
        }

        let total = candidates.bucketRecordCount
        var hashed = 0
        var groups: [DuplicateGroup] = []
        let buckets = candidates.candidateBuckets
        let sizes = buckets.keys.sorted()
        for size in sizes {
            guard let records = buckets[size], records.count >= 2 else { continue }
            var byDigest: [String: [Record]] = [:]
            for record in records {
                try Task.checkCancellation()
                if hashed == 0 || lastUpdate.duration(to: .now) >= .milliseconds(150) {
                    await onProgress(DuplicateProgress(phase: .hashing, filesSeen: seen, candidates: total, hashed: hashed, currentPath: record.url.path))
                    lastUpdate = .now
                    try Task.checkCancellation()
                }
                do {
                    if let digest = try DuplicateHasher.digest(of: record.url, expectedBytes: record.logical) {
                        byDigest[digest, default: []].append(record)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    unreadable += 1
                }
                hashed += 1
                if hashed == total {
                    await onProgress(DuplicateProgress(phase: .hashing, filesSeen: seen, candidates: total, hashed: hashed, currentPath: record.url.path))
                }
            }
            for (digest, matches) in byDigest where matches.count >= 2 {
                let built = group(digest: digest, records: matches, kept: kept)
                if !built.extras.isEmpty {
                    groups.append(built)
                }
            }
        }
        try Task.checkCancellation()
        groups.sort { lhs, rhs in
            lhs.reclaimableBytes == rhs.reclaimableBytes ? lhs.digest < rhs.digest : lhs.reclaimableBytes > rhs.reclaimableBytes
        }
        return DuplicateReport(root: root, completedAt: Date(), groups: groups, filesSeen: seen, filesHashed: hashed,
                               skippedHardLinks: hardLinks, skippedCloudItems: cloud, skippedLinks: links,
                               unreadableCount: unreadable + errors.count, omittedVolumes: volumes, bounded: candidates.bounded)
    }

    /// The kept copy is the oldest known modification, then the earliest path. A missing date is not treated as old.
    private static func retainedIndex(_ records: [Record]) -> Int {
        records.indices.min { lhs, rhs in
            let left = records[lhs]
            let right = records[rhs]
            switch (left.modified, right.modified) {
            case let (l?, r?) where l != r: return l < r
            case (.some, .none): return true
            case (.none, .some): return false
            default: return left.url.path < right.url.path
            }
        } ?? 0
    }

    private static func group(digest: String, records: [Record], kept: Set<String>) -> DuplicateGroup {
        let original = retainedIndex(records)
        let files = records.enumerated().map { index, record in
            DuplicateFile(url: record.url, logicalBytes: record.logical, allocatedBytes: record.allocated, identity: record.identity,
                          modified: record.modified, digest: digest, retained: index == original, kept: kept.contains(record.url.path))
        }.sorted { lhs, rhs in
            if lhs.retained != rhs.retained { return lhs.retained }
            return lhs.url.path < rhs.url.path
        }
        return DuplicateGroup(digest: digest, files: files)
    }

    /// Keeps unique singletons and multi-file size buckets separately bounded, evicting the smallest sizes
    /// first so small unique files never starve detection of larger duplicate candidates.
    private struct DuplicateCandidates {
        let limit: Int
        let perSize: Int
        private var singles: [Int64: Record] = [:]
        private var singletonHeap: [Int64] = []
        private var buckets: [Int64: [Record]] = [:]
        private var bucketHeap: [Int64] = []
        private(set) var bucketRecordCount = 0
        private(set) var bounded = false

        init(limit: Int, perSize: Int) {
            self.limit = max(2, limit)
            self.perSize = max(2, perSize)
        }

        var candidateBuckets: [Int64: [Record]] { buckets }

        mutating func insert(_ record: Record) {
            if var group = buckets[record.logical] {
                guard group.count < perSize else {
                    bounded = true
                    return
                }
                if bucketRecordCount >= limit {
                    guard evictBucket(smallerThan: record.logical, slotsNeeded: 1) else {
                        bounded = true
                        return
                    }
                }
                group.append(record)
                buckets[record.logical] = group
                bucketRecordCount += 1
                return
            }

            if let first = singles.removeValue(forKey: record.logical) {
                guard bucketRecordCount + 2 <= limit || evictBucket(smallerThan: record.logical, slotsNeeded: 2) else {
                    bounded = true
                    return
                }
                buckets[record.logical] = [first, record]
                bucketRecordCount += 2
                Self.push(record.logical, into: &bucketHeap)
                if bucketHeap.count > limit * 2 { bucketHeap = Self.heapify(buckets.keys) }
                return
            }

            if singles.count < limit {
                singles[record.logical] = record
                Self.push(record.logical, into: &singletonHeap)
                if singletonHeap.count > limit * 2 { singletonHeap = Self.heapify(singles.keys) }
                return
            }

            bounded = true
            if let minSize = Self.peekLiveMin(heap: &singletonHeap, present: { singles[$0] != nil }), record.logical > minSize {
                _ = Self.popMin(from: &singletonHeap)
                singles.removeValue(forKey: minSize)
                singles[record.logical] = record
                Self.push(record.logical, into: &singletonHeap)
                if singletonHeap.count > limit * 2 { singletonHeap = Self.heapify(singles.keys) }
            }
        }

        private mutating func evictBucket(smallerThan size: Int64, slotsNeeded: Int) -> Bool {
            while bucketRecordCount + slotsNeeded > limit {
                guard let minSize = Self.peekLiveMin(heap: &bucketHeap, present: { buckets[$0] != nil }),
                      size > minSize,
                      let evicted = buckets.removeValue(forKey: minSize) else {
                    return false
                }
                _ = Self.popMin(from: &bucketHeap)
                bucketRecordCount -= evicted.count
                bounded = true
            }
            return true
        }

        private static func peekLiveMin(heap: inout [Int64], present: (Int64) -> Bool) -> Int64? {
            while let top = heap.first {
                if present(top) { return top }
                _ = popMin(from: &heap)
            }
            return nil
        }

        private static func push(_ value: Int64, into heap: inout [Int64]) {
            heap.append(value)
            var index = heap.count - 1
            while index > 0 {
                let parent = (index - 1) / 2
                guard heap[index] < heap[parent] else { break }
                heap.swapAt(index, parent)
                index = parent
            }
        }

        private static func popMin(from heap: inout [Int64]) -> Int64? {
            guard !heap.isEmpty else { return nil }
            let first = heap[0]
            let last = heap.removeLast()
            if !heap.isEmpty {
                heap[0] = last
                siftDown(0, in: &heap)
            }
            return first
        }

        private static func siftDown(_ start: Int, in heap: inout [Int64]) {
            var index = start
            while index * 2 + 1 < heap.count {
                let left = index * 2 + 1
                let right = left + 1
                let smallest = right < heap.count && heap[right] < heap[left] ? right : left
                guard heap[smallest] < heap[index] else { break }
                heap.swapAt(index, smallest)
                index = smallest
            }
        }

        private static func heapify(_ keys: some Sequence<Int64>) -> [Int64] {
            var heap = Array(keys)
            guard heap.count > 1 else { return heap }
            for index in stride(from: heap.count / 2 - 1, through: 0, by: -1) {
                siftDown(index, in: &heap)
            }
            return heap
        }
    }
}

private final class EnumerationErrors {
    var count = 0
}

public enum DuplicateCleanup {
    /// Builds a Trash item only for an extra copy whose bytes still hash to the reviewed digest and whose identity still matches.
    public static func item(for file: DuplicateFile, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> RemovalItem? {
        guard !file.retained, !file.kept else { return nil }
        var info = stat()
        guard StorageCleanup.blockedReason(file.url, home: home) == nil,
              FileIdentity.read(file.url) == file.identity,
              lstat(file.url.path, &info) == 0, Int64(info.st_size) == file.logicalBytes,
              let signature = try? RemovalSignature.read(file.url),
              FileIdentity.read(file.url) == file.identity else { return nil }
        return RemovalItem(url: file.url, kind: .file, confidence: .exact,
                           reason: "An exact copy. The original in this group is kept.",
                           warning: nil, size: file.allocatedBytes, identity: file.identity, signature: signature,
                           parentPath: UninstallPlanner.canonicalParent(file.url), action: .trash, isRequired: false)
    }
}

private struct Inode: Hashable {
    let device: UInt64
    let inode: UInt64
}

private struct Record: Sendable {
    let url: URL
    let logical: Int64
    let allocated: Int64
    let identity: FileIdentity
    let modified: Date?
}
