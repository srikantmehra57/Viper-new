import XCTest
@testable import ViperCore

final class UpdateReviewTests: XCTestCase {
    private let brew = URL(fileURLWithPath: "/opt/homebrew/bin/brew")
    private let brewAlt = URL(fileURLWithPath: "/usr/local/bin/brew")
    private let npm = URL(fileURLWithPath: "/usr/local/bin/npm")

    private func update(_ name: String, package: String? = nil, installed: String = "1.0", available: String = "2.0",
                        source: UpdateSource = .homebrew, executable: URL? = nil, dependencies: [String] = []) -> AvailableUpdate {
        var update = AvailableUpdate(name: name, package: package ?? name, installed: installed, available: available,
                                     source: source, executable: executable, isCask: false, storeURL: nil)
        update.dependencies = dependencies
        return update
    }

    func testIgnoreKeyTracksVersionAndLocation() {
        let base = update("wget", available: "2.0", executable: brew)
        XCTAssertNotEqual(base.ignoreKey, update("wget", available: "2.1", executable: brew).ignoreKey)
        XCTAssertNotEqual(base.ignoreKey, update("wget", available: "2.0", executable: brewAlt).ignoreKey)
    }

    func testHomebrewDependenciesMatchTheSameExecutableOnly() {
        let tool = update("tool", executable: brew, dependencies: ["openssl@3", "homebrew/core/libyaml", "zlib"])
        let openssl = update("openssl@3", executable: brew)
        let opensslElsewhere = update("openssl@3", executable: brewAlt)
        let libyaml = update("libyaml", executable: brew)
        let items = UpdateReview.items(for: [tool], all: [tool, openssl, opensslElsewhere, libyaml], ignored: [])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].outdatedDependencies.map(\.id), [openssl.id, libyaml.id])
        XCTAssertTrue(items[0].ignoredDependencies.isEmpty)
        XCTAssertEqual(items[0].otherDependencies, ["zlib"])
    }

    func testIgnoredDepsAreFlaggedAndExtraChangesExcludeSelected() {
        let dep = update("dep", executable: brew)
        let shared = update("shared", executable: brew)
        let first = update("first", executable: brew, dependencies: ["dep", "shared"])
        let second = update("second", executable: brew, dependencies: ["shared"])
        let all = [first, second, dep, shared]
        let items = UpdateReview.items(for: [first, second, dep], all: all, ignored: [dep.ignoreKey])
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].ignoredDependencies.map(\.id), [dep.id])
        // dep is selected itself, and shared is a dependency of two items but listed once.
        XCTAssertEqual(UpdateReview.extraChanges(items).map(\.id), [shared.id])
    }

    func testSkipsUnupgradableEntriesAndPreservesOrder() {
        let store = AvailableUpdate(name: "App", package: "com.example.app", installed: "1.0", available: "2.0",
                                    source: .appStore, executable: nil, isCask: false,
                                    storeURL: URL(string: "macappstore://itunes.apple.com/app/id1"))
        let badNpm = update("bad", available: "latest", source: .npm, executable: npm)
        let brewItem = update("tool", executable: brew)
        let npmItem = update("pkg", available: "2.0.0", source: .npm, executable: npm)
        let items = UpdateReview.items(for: [store, brewItem, badNpm, npmItem], all: [], ignored: [])
        XCTAssertEqual(items.map(\.id), [brewItem.id, npmItem.id])
    }

    func testNpmItemsCarryNoDependencyInfo() {
        let npmItem = update("pkg", available: "2.0.0", source: .npm, executable: npm)
        let items = UpdateReview.items(for: [npmItem], all: [npmItem], ignored: [])
        XCTAssertTrue(items[0].outdatedDependencies.isEmpty)
        XCTAssertTrue(items[0].ignoredDependencies.isEmpty)
        XCTAssertTrue(items[0].otherDependencies.isEmpty)
    }

    func testUpdateCheckSummaryExcludesNonUpdatableNpmAndIgnoredEntries() {
        let validBrew = update("wget", executable: brew)
        let validNpm = update("pkg", available: "2.0.0", source: .npm, executable: npm)
        let nonSemverNpm = update("tagpkg", available: "latest", source: .npm, executable: npm)
        let twoPartNpm = update("shortpkg", available: "2.0", source: .npm, executable: npm)
        let ignoredBrew = update("ignored", executable: brew)
        let report = UpdateReport(updates: [validBrew, validNpm, nonSemverNpm, twoPartNpm, ignoredBrew])
        let summary = UpdateCheckSummary(report: report, ignored: [ignoredBrew.ignoreKey])
        XCTAssertEqual(summary.confirmedUpdates, 2)
    }

    func testNpmListToleratesProblemsWithValidDependenciesAndBrewInfoParsesRevision() throws {
        let npmJSON = Data(#"{"problems":["peer dep missing: foo@^1.0.0"],"dependencies":{"tsx":{"version":"4.19.2"},"foo":{"missing":true}}}"#.utf8)
        XCTAssertEqual(try PackageProvider.parseNpmList(npmJSON), ["tsx": "4.19.2"])
        let missingOnly = Data(#"{"problems":["missing: foo@^1.0.0"],"dependencies":{"foo":{"missing":true}}}"#.utf8)
        XCTAssertThrowsError(try PackageProvider.parseNpmList(missingOnly))

        let formulaJSON = Data(#"{"formulae":[{"name":"ffmpeg","versions":{"stable":"7.1.1"},"revision":2}]}"#.utf8)
        let revised = try PackageProvider.parseBrewInfo(formulaJSON, key: "homebrewFormula:ffmpeg", cask: false)
        XCTAssertEqual(revised.version, "7.1.1_2")

        let unrevisedJSON = Data(#"{"formulae":[{"name":"wget","versions":{"stable":"1.25.0"},"revision":0}]}"#.utf8)
        let plain = try PackageProvider.parseBrewInfo(unrevisedJSON, key: "homebrewFormula:wget", cask: false)
        XCTAssertEqual(plain.version, "1.25.0")
    }
}
