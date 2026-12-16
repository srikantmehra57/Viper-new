import Darwin
import XCTest
@testable import ViperCore

/// Opt-in, repeatable storage-scan baseline on a synthetic tree. Correctness is asserted; timings are reported, not judged.
final class ScanPerformanceTests: XCTestCase {
    private static let folders = 200
    private static let filesPerFolder = 100
    private static let depth = 3

    /// Deterministic tree: `folders` top-level folders, each nested `depth` levels, files spread across levels.
    private func makeFixture() throws -> (root: URL, files: Int, bytes: Int) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("viper-scan-benchmark-\(UUID().uuidString)", isDirectory: true)
        var files = 0
        var bytes = 0
        for folder in 0..<Self.folders {
            var directory = root.appendingPathComponent("folder-\(folder)", isDirectory: true)
            for level in 0..<Self.depth {
                if level > 0 { directory.appendPathComponent("level-\(level)", isDirectory: true) }
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let count = Self.filesPerFolder / Self.depth + (level == 0 ? Self.filesPerFolder % Self.depth : 0)
                for index in 0..<count {
                    let size = ((folder * 31 + level * 7 + index) % 16) * 512
                    try Data(repeating: 1, count: size).write(to: directory.appendingPathComponent("file-\(index).bin"))
                    files += 1
                    bytes += size
                }
            }
        }
        return (root, files, bytes)
    }

    /// Current physical footprint, the figure Activity Monitor's Memory column reports.
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private actor Peak {
        var value = 0.0
        func sample() { value = max(value, ScanPerformanceTests.footprintMB()) }
    }

    @MainActor private static func mainActorHop() {}

    /// `hopsToMainActor` mirrors AppModel.startScan, whose progress handler awaits the main actor every 150 ms.
    private func benchmark(label: String, hopsToMainActor: Bool) async throws {
        guard ProcessInfo.processInfo.environment["VIPER_RUN_PERFORMANCE_BENCHMARKS"] == "1" else {
            throw XCTSkip("Set VIPER_RUN_PERFORMANCE_BENCHMARKS=1 and use -c release to run the benchmark.")
        }
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let runs = 5
        var durations: [Double] = []
        var growth: [Double] = []
        for _ in 0..<runs {
            let before = Self.footprintMB()
            let peak = Peak()
            await peak.sample()
            let progress: @Sendable (ScanProgress) async -> Void = { _ in
                if hopsToMainActor { await Self.mainActorHop() }
                await peak.sample()
            }
            let start = ContinuousClock.now
            let result = try await StorageScanner.scan(root: fixture.root, largestFileLimit: 1_000, onProgress: progress)
            let elapsed = start.duration(to: .now)
            await peak.sample()
            durations.append(Double(elapsed.components.seconds) * 1_000 + Double(elapsed.components.attoseconds) / 1e15)
            growth.append(await peak.value - before)
            XCTAssertEqual(result.files, fixture.files)
            XCTAssertEqual(result.logicalBytes, Int64(fixture.bytes))
            XCTAssertEqual(result.largestFolders.count, min(12, Self.folders))
            XCTAssertEqual(result.largestFiles.count, min(1_000, fixture.files))
        }
        let sorted = durations.sorted()
        let median = sorted[runs / 2]
        print(String(format: "SCAN_BENCHMARK mode=%@ files=%d folders=%d runs=%d median_ms=%.1f min_ms=%.1f max_ms=%.1f files_per_s=%.0f footprint_growth_mb_median=%.1f footprint_growth_mb_max=%.1f footprint_after_mb=%.1f",
                     label, fixture.files, Self.folders * Self.depth, runs, median, sorted[0], sorted[runs - 1],
                     Double(fixture.files) / (median / 1_000), growth.sorted()[runs / 2], growth.max() ?? 0, Self.footprintMB()))
    }

    func testStorageScanBenchmarkAsInApp() async throws { try await benchmark(label: "app-progress", hopsToMainActor: true) }
    func testStorageScanBenchmarkWithoutSuspension() async throws { try await benchmark(label: "no-suspension", hopsToMainActor: false) }
}

extension ScanPerformanceTests {
    @MainActor private final class ProgressCounter {
        var count = 0
        func receive(_ update: DuplicateProgress) {
            if update.phase == .hashing { count += 1 }
        }
    }

    func testDuplicateHashProgressBenchmark() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["VIPER_RUN_PERFORMANCE_BENCHMARKS"] == "1",
                          "Enable performance benchmarks for the release build.")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let pairs = 2_000
        for size in 1...pairs {
            let data = Data(repeating: 42, count: size)
            for suffix in ["a", "b"] {
                try data.write(to: root.appendingPathComponent("\(size)-\(suffix)"))
            }
        }
        for run in 1...5 {
            let counter = await ProgressCounter()
            let start = ContinuousClock.now
            let report = try await DuplicateFinder.find(root: root) { update in await counter.receive(update) }
            let duration = start.duration(to: .now)
            let count = await counter.count
            XCTAssertLessThanOrEqual(count, 2 + Int(duration / .milliseconds(150)))
            XCTAssertEqual(report.filesHashed, pairs * 2)
            XCTAssertEqual(report.groups.count, pairs)
            print("DUPLICATE_BENCHMARK run=\(run) pairs=\(pairs) callbacks=\(count) duration=\(duration)")
        }
    }
}
