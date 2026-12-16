import Foundation
import Darwin

/// Read-only traversal. The UI owns cancellation and invokes this off the main actor.
public enum StorageScanner {
    public static func scan(
        root: URL,
        excluding excludedFolders: [URL] = [],
        includeHiddenFiles: Bool = true,
        largestFileLimit: Int = 100,
        onProgress: @Sendable (ScanProgress) async -> Void = { _ in }
    ) async throws -> ScanResult {
        let input = root.standardizedFileURL
        let manager = FileManager.default
        let rootValues = try input.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard rootValues.isDirectory == true, rootValues.isSymbolicLink != true else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        // The enumerator yields fully resolved paths (/var → /private/var via firmlink), so the root is canonicalized the same way.
        let root = URL(fileURLWithPath: Self.canonicalPath(of: input))
        var rootInfo = stat()
        guard lstat(root.path, &rootInfo) == 0 else { throw CocoaError(.fileReadNoPermission) }

        // Error handlers run synchronously on this traversal's executor.
        let errors = ScanErrors()
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey,
            .fileSizeKey, .fileAllocatedSizeKey, .isUbiquitousItemKey,
            .ubiquitousItemDownloadingStatusKey
        ]
        guard let iterator = manager.enumerator(
            at: root, includingPropertiesForKeys: Array(keys), options: includeHiddenFiles ? [] : [.skipsHiddenFiles],
            errorHandler: { url, _ in errors.record(url.path); return true }
        ) else { throw CocoaError(.fileReadNoPermission) }

        var files = 0
        var logical: Int64 = 0
        var allocated: Int64 = 0
        var categories: [StorageCategory: Int64] = [:]
        var folderTotals: [String: (files: Int, allocated: Int64)] = [:]
        var largest = LargestFiles(limit: min(max(largestFileLimit, 1), 5_000))
        var oldest = OldestFiles(limit: min(max(largestFileLimit, 1), 5_000))
        var rootLargest = LargestFiles(limit: 6)
        let prefix = root.path == "/" ? "/" : root.path + "/"
        var links = 0
        var cloud = 0
        var duplicates = 0
        var volumes = 0
        var identities = Set<HardLinkIdentity>()
        let excludedPaths = excludedFolders.map { Self.canonicalPath(of: $0.standardizedFileURL) }
        var lastUpdate = ContinuousClock.now

        enum Step { case advance, emitProgress(String), finished }
        // Foundation's enumerator and resource values autorelease; the pool keeps footprint flat even
        // when the caller's progress callback never suspends the task.
        scanLoop: while true {
            try Task.checkCancellation()
            let step = autoreleasepool { () -> Step in
                guard let url = iterator.nextObject() as? URL else { return .finished }
                if excludedPaths.contains(where: { url.path == $0 || url.path.hasPrefix($0 + "/") }) {
                    iterator.skipDescendants()
                    return .advance
                }
                do {
                    let values = try url.resourceValues(forKeys: keys)
                    if values.isSymbolicLink == true {
                        links += 1
                        iterator.skipDescendants()
                        return .advance
                    }
                    if values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus == .notDownloaded {
                        cloud += 1
                        iterator.skipDescendants()
                        return .advance
                    }
                    var info = stat()
                    guard lstat(url.path, &info) == 0 else { errors.record(url.path); return .advance }
                    // A second link check handles entries changed after resource-value lookup.
                    if (info.st_mode & S_IFMT) == S_IFLNK {
                        links += 1
                        iterator.skipDescendants()
                        return .advance
                    }
                    if info.st_dev != rootInfo.st_dev {
                        volumes += 1
                        iterator.skipDescendants()
                        return .advance
                    }
                    // lstat is authoritative. Resource values can be missing for a file that is still a regular file.
                    guard (info.st_mode & S_IFMT) == S_IFREG else { return .advance }
                    if info.st_nlink > 1 {
                        guard identities.insert(HardLinkIdentity(device: info.st_dev, inode: info.st_ino)).inserted else {
                            duplicates += 1
                            return .advance
                        }
                    }
                    let logicalSize = max(0, Int64(info.st_size))
                    let allocatedSize = max(0, Int64(info.st_blocks) * 512)
                    let relative = String(url.path.dropFirst(prefix.count))
                    let category = StorageCategory.classify(url, relativePath: relative)
                    files += 1
                    logical += logicalSize
                    allocated += allocatedSize
                    categories[category, default: 0] += allocatedSize
                    if relative.contains("/"), let top = relative.split(separator: "/", maxSplits: 1).first {
                        var total = folderTotals[String(top)] ?? (0, 0)
                        total.files += 1
                        total.allocated += allocatedSize
                        folderTotals[String(top)] = total
                    }
                    let identity = FileIdentity.snapshot(info)
                    let modified = FileIdentity.date(seconds: Int64(info.st_mtimespec.tv_sec), nanoseconds: Int64(info.st_mtimespec.tv_nsec))
                    let opened = FileIdentity.date(seconds: Int64(info.st_atimespec.tv_sec), nanoseconds: Int64(info.st_atimespec.tv_nsec))
                    let file = StorageFile(url: url, logicalBytes: logicalSize, allocatedBytes: allocatedSize, category: category,
                                           identity: identity, modified: modified, opened: opened)
                    largest.insert(file)
                    oldest.insert(file)
                    if !relative.contains("/") { rootLargest.insert(file) }
                    if lastUpdate.duration(to: .now) >= .milliseconds(150) {
                        return .emitProgress(url.deletingLastPathComponent().lastPathComponent)
                    }
                } catch {
                    errors.record(url.path)
                }
                return .advance
            }
            switch step {
            case .finished: break scanLoop
            case .advance: continue
            case .emitProgress(let folder):
                await onProgress(ScanProgress(files: files, allocatedBytes: allocated, currentFolder: folder))
                lastUpdate = .now
            }
        }
        try Task.checkCancellation()
        let folders = folderTotals.map { FolderTotal(name: $0.key, url: root.appendingPathComponent($0.key), files: $0.value.files, allocatedBytes: $0.value.allocated) }
            .sorted { $0.allocatedBytes == $1.allocatedBytes ? $0.name < $1.name : $0.allocatedBytes > $1.allocatedBytes }
        return ScanResult(
            root: root, completedAt: Date(), files: files, logicalBytes: logical,
            allocatedBytes: allocated, categories: categories, largestFiles: largest.sorted,
            largestRootFiles: rootLargest.sorted, largestFolders: Array(folders.prefix(12)),
            skippedLinks: links, skippedCloudItems: cloud, duplicateHardLinks: duplicates,
            unreadableCount: errors.count, unreadableExamples: errors.examples, omittedVolumes: volumes,
            oldestFiles: oldest.sorted
        )
    }

    /// The resolved form the enumerator yields, including firmlinks like /var → /private/var that `resolvingSymlinksInPath` leaves alone.
    public static func canonicalPath(of url: URL) -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(url.path, &buffer) != nil else { return url.path }
        return String(cString: buffer)
    }
}

private struct HardLinkIdentity: Hashable {
    let device: dev_t
    let inode: ino_t
}

private final class ScanErrors {
    var count = 0
    var examples: [String] = []
    func record(_ path: String) {
        count += 1
        if examples.count < 8 { examples.append(path) }
    }
}
