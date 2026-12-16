// Audit-only probe. Uses its own fixture directory and a fake Trash callback.
// No user files are removed and no package managers are invoked.
import Foundation
import ViperCore

@main
struct CleanupAudit {
    static func main() async throws {
        let fm = FileManager.default
        let fixture = URL(fileURLWithPath: fm.currentDirectoryPath)
            .appendingPathComponent(".build/viper-audit-fixture-" + UUID().uuidString)
        try fm.createDirectory(at: fixture, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: fixture) }
        let file = fixture.appendingPathComponent("Movies/reviewed.mov")
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 8192).write(to: file)
        let before = FileIdentity.read(file)
        let scan = try await StorageScanner.scan(root: fixture)
        guard let scanned = scan.largestFiles.first else { fatalError("Missing fixture") }
        let replacement = fixture.appendingPathComponent("replacement.mov")
        try Data(repeating: 0x42, count: 8192).write(to: replacement)
        try fm.removeItem(at: file)
        try fm.moveItem(at: replacement, to: file)
        print("Storage file identity changed: \(before != FileIdentity.read(file))")
        let candidate = StorageCleanup.item(for: scanned, home: fixture)
        print("Stale scan still accepted: \(candidate != nil)")
        if let candidate {
            let outcomes = await CleanupExecutor.trash([candidate], isAllowed: { _ in nil }, trash: { _ in nil })
            print("Fake Trash callback reached: \(outcomes.first?.result.succeeded == true)")
            print("Fixture file still exists: \(fm.fileExists(atPath: file.path))")
        }

        let library = fixture.appendingPathComponent("Library")
        let cache = library.appendingPathComponent("Caches/com.audit.example")
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data(repeating: 0x43, count: 1024).write(to: cache.appendingPathComponent("cache.bin"))
        let report = try LeftoverScanner.scan(library: library, installedIdentifiers: [],
                                             inventoryIncomplete: true, isKnownApp: { _ in false })
        print("Incomplete inventory offered leftover count: \(report.items.count)")
        print("Incomplete inventory marked exact: \(report.items.first?.confidence == .exact)")
        print("Incomplete inventory default-selectable: \(report.items.first?.selectedByDefault == true)")
    }
}
