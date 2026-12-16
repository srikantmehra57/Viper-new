import Foundation

/// A bounded heap whose root is the least useful retained result (smallest size, then latest path).
/// Each accepted file costs O(log limit); presentation order is computed once after traversal.
struct LargestFiles {
    private struct Entry {
        let file: StorageFile
        let path: String

        func precedes(_ other: Entry) -> Bool {
            file.allocatedBytes == other.file.allocatedBytes
                ? path < other.path : file.allocatedBytes > other.file.allocatedBytes
        }
    }

    private let limit: Int
    private var heap: [Entry] = []

    init(limit: Int) {
        self.limit = max(0, limit)
    }

    var sorted: [StorageFile] { heap.sorted { $0.precedes($1) }.map(\.file) }

    mutating func insert(_ file: StorageFile) {
        guard limit > 0 else { return }
        // Most files are discarded without converting their URL to a path.
        if heap.count == limit, file.allocatedBytes < heap[0].file.allocatedBytes { return }
        let entry = Entry(file: file, path: file.url.path)
        if heap.count < limit {
            heap.append(entry)
            var index = heap.count - 1
            while index > 0 {
                let parent = (index - 1) / 2
                guard heap[parent].precedes(heap[index]) else { break }
                heap.swapAt(parent, index)
                index = parent
            }
        } else {
            guard entry.precedes(heap[0]) else { return }
            heap[0] = entry
            var index = 0
            while index * 2 + 1 < heap.count {
                let left = index * 2 + 1
                let right = left + 1
                let worst = right < heap.count && heap[left].precedes(heap[right]) ? right : left
                guard heap[index].precedes(heap[worst]) else { break }
                heap.swapAt(index, worst)
                index = worst
            }
        }
    }
}

/// Bounded oldest-file list. The root is the newest retained file, which is the first one replaced.
struct OldestFiles {
    private struct Entry {
        let file: StorageFile
        let path: String

        func precedes(_ other: Entry) -> Bool {
            guard let left = file.modified, let right = other.file.modified else { return file.modified != nil }
            if left != right { return left < right }
            return path < other.path
        }
    }

    private let limit: Int
    private var heap: [Entry] = []

    init(limit: Int) { self.limit = max(0, limit) }

    var sorted: [StorageFile] { heap.sorted { $0.precedes($1) }.map(\.file) }

    mutating func insert(_ file: StorageFile) {
        guard limit > 0, let modified = file.modified, file.allocatedBytes >= StorageFileList.oldCandidateMinimum else { return }
        if heap.count == limit, let newest = heap[0].file.modified, modified > newest { return }
        let entry = Entry(file: file, path: file.url.path)
        if heap.count < limit {
            heap.append(entry)
            var index = heap.count - 1
            while index > 0 {
                let parent = (index - 1) / 2
                guard heap[parent].precedes(heap[index]) else { break }
                heap.swapAt(parent, index)
                index = parent
            }
        } else {
            guard entry.precedes(heap[0]) else { return }
            heap[0] = entry
            var index = 0
            while index * 2 + 1 < heap.count {
                let left = index * 2 + 1
                let right = left + 1
                let worst = right < heap.count && heap[left].precedes(heap[right]) ? right : left
                guard heap[index].precedes(heap[worst]) else { break }
                heap.swapAt(index, worst)
                index = worst
            }
        }
    }
}
