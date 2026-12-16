import Darwin
import Foundation

/// Paths currently held open by processes on this Mac. Used so cleanup will not take a file an app is using.
public enum OpenFiles {
    /// Point-in-time index of open files and their ancestor folders for O(1) per-item checks across a batch.
    public struct Snapshot: Sendable {
        private let exactPaths: Set<String>
        private let ancestorDirectories: Set<String>

        fileprivate init(exactPaths: Set<String>, ancestorDirectories: Set<String>) {
            self.exactPaths = exactPaths
            self.ancestorDirectories = ancestorDirectories
        }

        /// True when any process captured in this snapshot had this file open, or had something open inside this folder.
        public func isInUse(_ url: URL) -> Bool {
            let path = OpenFiles.canonical(url.path)
            return exactPaths.contains(path) || ancestorDirectories.contains(path)
        }
    }

    /// Captures all readable open vnode paths across processes once for fast batch checking.
    public static func captureSnapshot() -> Snapshot {
        let paths = openPaths()
        var ancestors: Set<String> = []
        for path in paths {
            var current = path
            while let slash = current.lastIndex(of: "/") {
                if slash == current.startIndex {
                    ancestors.insert("/")
                    break
                }
                current = String(current[..<slash])
                guard ancestors.insert(current).inserted else { break }
            }
        }
        return Snapshot(exactPaths: paths, ancestorDirectories: ancestors)
    }

    /// True when any process has this file open, or has something open inside this folder.
    public static func isInUse(_ url: URL) -> Bool {
        let prefix = canonical(url.path)
        let childPrefix = prefix == "/" ? "/" : prefix + "/"
        return openPaths().contains { $0 == prefix || $0.hasPrefix(childPrefix) }
    }

    private static func openPaths() -> Set<String> {
        var rawSeen = Set<String>()
        var paths = Set<String>()
        let fdStride = MemoryLayout<proc_fdinfo>.size
        let maxDescriptors = 65_536
        for pid in allPIDs() {
            let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard needed > 0 else { continue }
            var capacity = min(max(64, Int(needed) / fdStride + 32), maxDescriptors)
            var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
            var wrote = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(capacity * fdStride))
            if wrote > 0, Int(wrote) >= capacity * fdStride, capacity < maxDescriptors {
                capacity = min(capacity * 2, maxDescriptors)
                descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: capacity)
                wrote = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &descriptors, Int32(capacity * fdStride))
            }
            guard wrote > 0 else { continue }
            let count = min(descriptors.count, Int(wrote) / fdStride)
            for descriptor in descriptors.prefix(count) where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var info = vnode_fdinfowithpath()
                let got = proc_pidfdinfo(pid, descriptor.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, Int32(MemoryLayout<vnode_fdinfowithpath>.size))
                guard got > 0 else { continue }
                let path = withUnsafePointer(to: &info.pvip.vip_path) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
                }
                if !path.isEmpty, rawSeen.insert(path).inserted {
                    paths.insert(canonical(path))
                }
            }
        }
        return paths
    }

    static func allPIDs() -> [pid_t] {
        var capacity = 512
        while capacity <= 16_384 {
            var buffer = [pid_t](repeating: 0, count: capacity)
            let wrote = proc_listallpids(&buffer, Int32(capacity * MemoryLayout<pid_t>.size))
            guard wrote > 0 else { return [] }
            // Unlike proc_listpids, proc_listallpids returns a pid count, not a byte count.
            if Int(wrote) < capacity { return Array(buffer.prefix(Int(wrote))).filter { $0 > 1 } }
            capacity *= 2
        }
        return []
    }

    private static func canonical(_ path: String) -> String {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(path, &buffer) != nil else { return path }
        return String(cString: buffer)
    }
}
