import XCTest
@testable import ViperCore

final class PackageOperationJournalTests: XCTestCase {
    private let brew = URL(fileURLWithPath: "/opt/homebrew/bin/brew")
    private let npm = URL(fileURLWithPath: "/usr/local/bin/npm")

    private var journalURL: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("viper-test-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("package-operations.json")
    }

    private func request(_ package: String, method: InstallMethod = .homebrewFormula) -> PackageRequest {
        PackageRequest(method: method, package: package,
                       runtime: PackageRuntime(manager: method == .npm ? .npm : .homebrew, executable: method == .npm ? npm : brew))!
    }

    private func item(_ name: String, method: InstallMethod = .homebrewFormula) -> PackageOperation.Item {
        .init(id: name, name: name, request: request(name, method: method), toVersion: "2.0")
    }

    private func update(_ package: String, available: String = "2.0", source: UpdateSource = .homebrew, executable: URL? = nil, isCask: Bool = false) -> AvailableUpdate {
        AvailableUpdate(name: package, package: package, installed: "1.0", available: available,
                        source: source, executable: executable ?? (source == .npm ? npm : brew), isCask: isCask, storeURL: nil)
    }

    func testWriteLoadUpsertAndInterruptedFiltering() throws {
        let url = journalURL
        var operation = PackageOperation(kind: .update, items: [item("one"), item("two")])
        try PackageOperationJournal.write(operation, to: url)
        XCTAssertEqual(PackageOperationJournal.load(from: url).count, 1)
        XCTAssertEqual(PackageOperationJournal.interrupted(PackageOperationJournal.load(from: url)).map(\.id), [operation.id])

        operation.items[0].state = .finished
        operation.items[0].outcome = "Updated"
        operation.items[1].state = .cancelled
        try PackageOperationJournal.write(operation, to: url)
        let loaded = PackageOperationJournal.load(from: url)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertTrue(loaded[0].isSettled)
        XCTAssertTrue(PackageOperationJournal.interrupted(loaded).isEmpty)

        var dismissed = PackageOperation(kind: .update, items: [item("three")])
        dismissed.acknowledged = true
        try PackageOperationJournal.write(dismissed, to: url)
        XCTAssertTrue(PackageOperationJournal.interrupted(PackageOperationJournal.load(from: url)).isEmpty)
    }

    func testTrimmingKeepsUnsettledAndEvictsOldestSettled() throws {
        let url = journalURL
        var settled: [PackageOperation] = []
        for index in 0..<3 {
            var op = PackageOperation(kind: .install, items: [item("settled-\(index)")])
            op.items[0].state = .finished
            settled.append(op)
            try PackageOperationJournal.write(op, to: url, limit: 3)
        }
        let open1 = PackageOperation(kind: .install, items: [item("open-1")])
        let open2 = PackageOperation(kind: .install, items: [item("open-2")])
        try PackageOperationJournal.write(open1, to: url, limit: 3)
        try PackageOperationJournal.write(open2, to: url, limit: 3)

        let loaded = PackageOperationJournal.load(from: url)
        XCTAssertEqual(loaded.count, 3)
        let ids = loaded.map(\.id)
        XCTAssertTrue(ids.contains(open1.id) && ids.contains(open2.id))
        XCTAssertTrue(ids.contains(settled[2].id))
        XCTAssertFalse(ids.contains(settled[0].id) || ids.contains(settled[1].id))
    }

    func testItemFromUpdateMapsEachSource() {
        let formula = PackageOperation.Item(update: update("tool"))
        XCTAssertEqual(formula?.request.method, .homebrewFormula)
        XCTAssertEqual(formula?.request.package, "tool")
        XCTAssertEqual(formula?.request.runtime.executable, brew)
        XCTAssertEqual(formula?.fromVersion, "1.0")
        XCTAssertEqual(formula?.toVersion, "2.0")

        XCTAssertEqual(PackageOperation.Item(update: update("app", isCask: true))?.request.method, .homebrewCask)

        var npmUpdate = update("pkg", available: "2.0.0", source: .npm)
        npmUpdate.registryURL = URL(string: "https://registry.npmjs.org")
        let npmItem = PackageOperation.Item(update: npmUpdate)
        XCTAssertEqual(npmItem?.request.method, .npm)
        XCTAssertEqual(npmItem?.registryURL?.absoluteString, "https://registry.npmjs.org")

        let store = AvailableUpdate(name: "App", package: "com.example.app", installed: "1.0", available: "2.0",
                                    source: .appStore, executable: nil, isCask: false,
                                    storeURL: URL(string: "macappstore://itunes.apple.com/app/id1"))
        XCTAssertNil(PackageOperation.Item(update: store))
        XCTAssertNil(PackageOperation.Item(update: update("pkg", available: "latest", source: .npm)))
    }

    func testRecoveryStatusDecisions() {
        let item = PackageOperation.Item(id: "x", name: "x", request: request("tool"), toVersion: "2.0")
        if case .unknown(let reason) = PackageOperationRecovery.status(kind: .update, item: item, currentVersion: nil, runtimeExists: false) {
            XCTAssertTrue(reason.contains(brew.path))
        } else { XCTFail("missing runtime should be unknown") }

        XCTAssertEqual(PackageOperationRecovery.status(kind: .install, item: item, currentVersion: "1.2", runtimeExists: true), .completed("1.2"))
        XCTAssertEqual(PackageOperationRecovery.status(kind: .install, item: item, currentVersion: nil, runtimeExists: true), .notCompleted(nil))

        XCTAssertEqual(PackageOperationRecovery.status(kind: .update, item: item, currentVersion: "2.0", runtimeExists: true), .completed("2.0"))
        XCTAssertEqual(PackageOperationRecovery.status(kind: .update, item: item, currentVersion: "1.0, 2.0", runtimeExists: true), .completed("2.0"))
        XCTAssertEqual(PackageOperationRecovery.status(kind: .update, item: item, currentVersion: "1.0", runtimeExists: true), .notCompleted("1.0"))
        XCTAssertEqual(PackageOperationRecovery.status(kind: .update, item: item, currentVersion: nil, runtimeExists: true), .notCompleted(nil))
    }

    func testUnfinishedContainsPendingAndStartedOnly() {
        var operation = PackageOperation(kind: .install, items: [item("a"), item("b"), item("c"), item("d")])
        operation.items[1].state = .started
        operation.items[2].state = .finished
        operation.items[3].state = .cancelled
        XCTAssertEqual(operation.unfinished.map(\.id), ["a", "b"])
        XCTAssertFalse(operation.isSettled)
        operation.items[0].state = .cancelled
        operation.items[1].state = .finished
        XCTAssertTrue(operation.isSettled)
    }
}
