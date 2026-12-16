import Darwin
import XCTest
@testable import ViperCore

final class BackendPerformanceTests: XCTestCase {
    private func files(count: Int) -> [StorageFile] {
        (0..<count).map { index in
            let size = Int64((index * 7_919) % 257) * 4_096
            return StorageFile(url: URL(fileURLWithPath: "/fixture/file-\(index)"), logicalBytes: size,
                               allocatedBytes: size, category: .other)
        }
    }

    private func precedes(_ a: StorageFile, _ b: StorageFile) -> Bool {
        a.allocatedBytes == b.allocatedBytes ? a.url.path < b.url.path : a.allocatedBytes > b.allocatedBytes
    }

    func testLargestFilesMatchesFullSortAcrossOrdersLimitsAndTies() {
        let input = files(count: 2_000)
        let sorted = input.sorted(by: precedes)
        for order in [input, Array(input.reversed()), sorted, Array(sorted.reversed())] {
            for limit in [0, 1, 6, 100, 500, 5_000] {
                var largest = LargestFiles(limit: limit)
                for file in order { largest.insert(file) }
                XCTAssertEqual(largest.sorted.map(\.id), Array(sorted.prefix(limit)).map(\.id))
            }
        }
    }

    func testProcessTreeVisitsOverlappingRootsOnlyOnce() {
        let roots = Set<pid_t>(2...201)
        var visits: [pid_t: Int] = [:]
        let result = ProcessTree.descendants(of: roots) { pid in
            visits[pid, default: 0] += 1
            return pid < 202 ? [pid + 1] : []
        }
        XCTAssertEqual(result, [202])
        XCTAssertEqual(visits.count, 201)
        XCTAssertTrue(visits.values.allSatisfy { $0 == 1 }, "Each process is inspected once even when every ancestor is a known root")
    }

    func testProcessTreeStillFindsReparentedChildrenAndAvoidsCycles() {
        // 20 was seen earlier but is no longer a child of 10; its new child must still be tracked.
        let graph: [pid_t: [pid_t]] = [10: [11], 11: [12], 12: [10], 20: [21], 21: [22, 0, 1]]
        let result = ProcessTree.descendants(of: [10, 20]) { graph[$0] ?? [] }
        XCTAssertEqual(result, [11, 12, 21, 22])
    }

    func testCommandOutputReadsRespectBudgetBeforeLoadingWholeFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("viper-output-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let contents = Data(repeating: 42, count: 200_000)
        try contents.write(to: file)
        XCTAssertEqual(try CommandRunner.readOutput(file, limit: contents.count), contents)
        for limit in [0, 1, 65_536, contents.count - 1] {
            XCTAssertThrowsError(try CommandRunner.readOutput(file, limit: limit)) { error in
                guard case CommandError.outputLimit = error else { return XCTFail("Unexpected error: \(error)") }
            }
        }
    }

    func testFastCommandCannotBypassOutputBudget() async throws {
        do {
            _ = try await CommandRunner.run(URL(fileURLWithPath: "/usr/bin/printf"), arguments: ["%8000001s", ""])
            XCTFail("Expected oversized command output to be rejected")
        } catch CommandError.outputLimit {}
    }

    /// Opt-in timing comparison; correctness stays asserted, but timings have no flaky pass/fail threshold.
    func testLargestFileSelectionBenchmark() throws {
        guard ProcessInfo.processInfo.environment["VIPER_RUN_PERFORMANCE_BENCHMARKS"] == "1" else {
            throw XCTSkip("Set VIPER_RUN_PERFORMANCE_BENCHMARKS=1 and use -c release to run the benchmark.")
        }
        let input = files(count: 20_000)
        let limit = 1_000
        var previous: [StorageFile] = []
        let start = ContinuousClock.now
        for file in input {
            // Previous StorageScanner.insertLargest implementation, retained as the measured baseline.
            let before: (StorageFile) -> Bool = { existing in
                file.allocatedBytes > existing.allocatedBytes || (file.allocatedBytes == existing.allocatedBytes && file.url.path < existing.url.path)
            }
            guard previous.count < limit || before(previous[previous.count - 1]) else { continue }
            let index = previous.firstIndex(where: before) ?? previous.count
            previous.insert(file, at: index)
            if previous.count > limit { previous.removeLast() }
        }
        let oldTime = start.duration(to: .now)
        let heapStart = ContinuousClock.now
        var largest = LargestFiles(limit: limit)
        for file in input { largest.insert(file) }
        let actual = largest.sorted
        let newTime = heapStart.duration(to: .now)
        XCTAssertEqual(actual.map(\.id), previous.map(\.id))
        print("STORAGE_BENCHMARK files=20000 retained=1000 baseline=\(oldTime) heap=\(newTime)")
    }
}
