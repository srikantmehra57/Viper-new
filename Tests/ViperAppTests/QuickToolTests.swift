import XCTest
@testable import Viper
@testable import ViperCore

/// Registry, matching, and pin persistence for the quick-tools palette.
@MainActor
final class QuickToolTests: XCTestCase {
    private var suite: String!

    override func setUp() async throws {
        try await super.setUp()
        suite = "viper-tests-\(UUID().uuidString)"
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        var env = AppEnvironment(supportDirectory: base.appendingPathComponent("support"), cachesDirectory: base.appendingPathComponent("caches"), defaults: UserDefaults(suiteName: suite)!)
        env.systemIntegration = false
        env.homeDirectory = base.appendingPathComponent("Home", isDirectory: true)
        env.readApplications = { AppInventoryResult(applications: [], searchedFolders: [], unavailableFolders: []) }
        AppEnvironment.current = env
    }

    override func tearDown() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        AppEnvironment.current = .live
        try? FileManager.default.removeItem(at: base)
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    func testRegistryIsFiniteUniqueAndStable() {
        XCTAssertEqual(QuickTool.allCases.count, 17)
        XCTAssertEqual(Set(QuickTool.allCases.map(\.id)).count, 17)
        XCTAssertEqual(QuickTool.updates.id, "open.updates")
        XCTAssertEqual(QuickTool.checkUpdates.id, "check.updates")
        XCTAssertEqual(QuickTool.allCases.map(\.id), QuickTool.allCases.map(\.rawValue))
        for tool in QuickTool.allCases {
            XCTAssertFalse(tool.title.isEmpty)
            XCTAssertFalse(tool.detail.isEmpty)
            // Navigation and work are named differently everywhere.
            XCTAssertTrue(tool.isOpenAction ? tool.title.hasPrefix("Open") : !tool.title.hasPrefix("Open"))
        }
    }

    func testSanitizedPinsDropsUnknownAndRepeats() {
        XCTAssertEqual(QuickTool.sanitizedPins(["open.storage", "gone.id", "open.storage", "scan.mac", "open.storage"]),
                       ["open.storage", "scan.mac"])
        XCTAssertEqual(QuickTool.sanitizedPins([]), [])
    }

    func testMatchingNeedsEveryTerm() {
        let model = AppModel()
        let updates = model.matchingQuickTools("updates").map(\.id)
        XCTAssertTrue(updates.contains("open.updates"))
        XCTAssertTrue(updates.contains("check.updates"))
        // Both terms must hit somewhere in the row text; Memory has neither.
        XCTAssertTrue(model.matchingQuickTools("check npm").contains(.checkUpdates))
        XCTAssertFalse(model.matchingQuickTools("check npm").contains(.memory))
        XCTAssertTrue(model.matchingQuickTools("zzzz nothing").isEmpty)
    }

    func testMatchingIgnoresCaseAndDiacritics() {
        let model = AppModel()
        XCTAssertTrue(model.matchingQuickTools("MEMORY").contains(.memory))
        XCTAssertTrue(model.matchingQuickTools("mémory").contains(.memory))
        XCTAssertTrue(model.matchingQuickTools("Open Storage").contains(.storage))
    }

    func testEmptyQueryListsFavoritesFirst() {
        let model = AppModel()
        model.settings.pinnedQuickTools = ["open.storage", "scan.mac"]
        let listed = model.matchingQuickTools("   ").map(\.id)
        XCTAssertEqual(Array(listed.prefix(2)), ["open.storage", "scan.mac"])
        XCTAssertEqual(Set(listed), Set(QuickTool.allCases.map(\.id)))
        XCTAssertEqual(listed.count, QuickTool.allCases.count)
        XCTAssertEqual(model.matchingQuickTools("").map(\.id), listed)
    }

    func testScanFolderDetailAbbreviatesHomeDescendantsOnly() {
        let model = AppModel()
        let home = AppEnvironment.current.homeDirectory.path
        model.selectedFolder = URL(fileURLWithPath: home)
        XCTAssertEqual(model.quickToolDetail(.scanFolder), "Measure what's inside ~.")
        model.selectedFolder = URL(fileURLWithPath: home + "/Projects/Viper")
        XCTAssertEqual(model.quickToolDetail(.scanFolder), "Measure what's inside ~/Projects/Viper.")
        // A sibling that merely shares the name prefix is not inside home and stays literal.
        model.selectedFolder = URL(fileURLWithPath: home + "Other/Documents")
        XCTAssertEqual(model.quickToolDetail(.scanFolder), "Measure what's inside \(home)Other/Documents.")
    }

    func testSettingsMigrationKeepsSafetyAndTheme() throws {
        let legacy = Data(#"{"theme":"Website","allowReviewedChanges":true,"pinnedQuickTools":["open.updates","not.a.tool","scan.mac","open.updates"]}"#.utf8)
        var decoded = try JSONDecoder().decode(AppSettings.self, from: legacy)
        XCTAssertEqual(decoded.theme, .website)
        XCTAssertTrue(decoded.allowReviewedChanges)
        XCTAssertEqual(decoded.pinnedQuickTools, ["open.updates", "scan.mac"])

        // Settings written before the palette existed decode with no pins and nothing else touched.
        let older = Data(#"{"theme":"Space","allowReviewedChanges":false}"#.utf8)
        decoded = try JSONDecoder().decode(AppSettings.self, from: older)
        XCTAssertEqual(decoded.pinnedQuickTools, [])
        XCTAssertFalse(decoded.allowReviewedChanges)

        // Encoding keeps pins in the same format for the next launch.
        decoded.pinnedQuickTools = ["check.updates"]
        let reloaded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(decoded))
        XCTAssertEqual(reloaded.pinnedQuickTools, ["check.updates"])
    }
}
