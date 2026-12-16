import Foundation

/// Which recorded timestamp an age filter uses. The two dates are never substituted for each other.
public enum StorageDateBasis: String, Sendable, Equatable, Hashable {
    case modified
    case opened
}

/// Filters the files a scan retained. It does not select anything for removal.
public enum StorageFileList {
    /// Old-file retention starts here. Smaller files can still appear among the largest results.
    public static let oldCandidateMinimum: Int64 = 10_000_000

    public struct Matches: Equatable, Sendable {
        public var files: [StorageFile]
        /// Files that passed every filter except age, because the chosen date was not recorded.
        public var unknownDates: Int
        public var kept: Int
    }

    /// Documents, images, video, and audio. Their age is not a reason to select them.
    public static func isPersonal(_ category: StorageCategory) -> Bool {
        switch category {
        case .documents, .images, .video, .audio: return true
        case .applications, .archives, .development, .other: return false
        }
    }

    /// Age is a way to narrow the list. It never produces a selection, including for personal files.
    public static func selection(forAgeOf files: [StorageFile]) -> Set<String> {
        _ = files
        return []
    }

    public static func match(_ files: [StorageFile], minimumBytes: Int64 = 0, category: StorageCategory? = nil, basis: StorageDateBasis = .modified,
                             olderThan days: Int? = nil, search: String = "", excluded: Set<String> = [], now: Date = Date()) -> Matches {
        var matched: [StorageFile] = []
        var unknown = 0
        var kept = 0
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let floor = max(0, minimumBytes)
        for file in files {
            if excluded.contains(file.id) {
                kept += 1
                continue
            }
            guard file.allocatedBytes >= floor else { continue }
            if let category, file.category != category { continue }
            if !query.isEmpty, !file.url.path.localizedCaseInsensitiveContains(query) { continue }
            if let days {
                guard let date = timestamp(file, basis: basis) else {
                    unknown += 1
                    continue
                }
                guard now.timeIntervalSince(date) >= Double(days) * 86_400 else { continue }
            }
            matched.append(file)
        }
        return Matches(files: matched, unknownDates: unknown, kept: kept)
    }

    /// The date the filter is allowed to use. A missing opened date is not replaced with the modification date.
    public static func timestamp(_ file: StorageFile, basis: StorageDateBasis) -> Date? {
        switch basis {
        case .modified: return file.modified
        case .opened: return file.opened
        }
    }
}
