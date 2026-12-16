import XCTest
@testable import ViperCore

final class MaintenanceUpgradeTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("viper-upgrade-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func fixture(after: String = "2.0", available: String = "2.0", status: Int = 0, offered: String = "2.0", revision: Int = 0, cask: Bool = false, metadataStatus: Int = 0, inventoryStatus: Int = 0) throws -> PackageUpgrade {
        let executable = folder.appendingPathComponent("brew")
        let infoJSON: String = cask
            ? "{\"casks\":[{\"token\":\"editor\",\"version\":\"\(offered)\",\"artifacts\":[{\"app\":[\"Editor.app\"]}]}]}"
            : "{\"formulae\":[{\"name\":\"wget\",\"versions\":{\"stable\":\"\(offered)\"},\"revision\":\(revision)}]}"
        let pkgName = cask ? "editor" : "wget"
        let script = """
        #!/bin/sh
        cd -- "$(dirname -- "$0")" || exit 99
        case "$1" in
          list)
            if [ -f started ]; then
              printf '%s %s\\n' '\(pkgName)' '\(after)'
              exit \(inventoryStatus)
            fi
            printf '%s 1.0\\n' '\(pkgName)'
            ;;
          info)
            printf '%s' '\(infoJSON)'
            exit \(metadataStatus)
            ;;
          upgrade)
            touch started
            exit \(status)
            ;;
          *) exit 99 ;;
        esac
        """
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return try XCTUnwrap(PackageUpgrade(AvailableUpdate(name: pkgName, package: pkgName, installed: "1.0", available: available, source: .homebrew, executable: executable, isCask: cask, storeURL: nil)))
    }

    func testExactVersionAndSuccessfulCommandAreRequired() async throws {
        let request = try fixture()
        let result = await PackageProvider.upgrade(request)
        XCTAssertEqual(result.outcome, .updated("2.0"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("started").path))
    }

    func testOlderVersionKeptBesideTheNewOneIsStillAnUpdate() async throws {
        // Homebrew lists every installed version, newest first or last.
        let newestFirst = await PackageProvider.upgrade(try fixture(after: "2.0 1.0"))
        XCTAssertEqual(newestFirst.outcome, .updated("2.0"))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("started"))
        let newestLast = await PackageProvider.upgrade(try fixture(after: "1.0 2.0"))
        XCTAssertEqual(newestLast.outcome, .updated("2.0"))
    }

    func testFailedCommandWithTargetInstalledIsNotSuccess() async throws {
        let result = await PackageProvider.upgrade(try fixture(status: 42))
        guard case .failed = result.outcome else { return XCTFail("Unexpected outcome: \(result.outcome)") }
    }

    func testWrongPostVersionIsNotSuccess() async throws {
        let result = await PackageProvider.upgrade(try fixture(after: "1.5"))
        guard case .failed = result.outcome else { return XCTFail("Unexpected outcome: \(result.outcome)") }
    }

    func testFailedPostInventoryWithValidOutputIsNotSuccess() async throws {
        let result = await PackageProvider.upgrade(try fixture(inventoryStatus: 42))
        guard case .failed = result.outcome else { return XCTFail("Unexpected outcome: \(result.outcome)") }
    }

    func testChangedMetadataDoesNotStartUpgrade() async throws {
        let result = await PackageProvider.upgrade(try fixture(offered: "2.1"))
        guard case .skipped = result.outcome else { return XCTFail("Unexpected outcome: \(result.outcome)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("started").path))
    }

    func testFailedMetadataWithValidOutputDoesNotStartUpgrade() async throws {
        let result = await PackageProvider.upgrade(try fixture(metadataStatus: 42))
        guard case .skipped = result.outcome else { return XCTFail("Unexpected outcome: \(result.outcome)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("started").path))
    }

    func testVersionDeltaClassifiesDottedVersions() {
        XCTAssertEqual(PackageUpgrade.versionDelta(from: "1.2.3", to: "2.0.0"), "major update — review release notes")
        XCTAssertEqual(PackageUpgrade.versionDelta(from: "1.2.3", to: "1.3.0"), "minor update")
        XCTAssertEqual(PackageUpgrade.versionDelta(from: "1.2.3", to: "1.2.4"), "patch update")
        XCTAssertEqual(PackageUpgrade.versionDelta(from: "2", to: "2.0.1"), "patch update")
        XCTAssertNil(PackageUpgrade.versionDelta(from: "latest", to: "2.0.0"))
    }

    func testFormulaUpgradeMatchesRevisedVersion() async throws {
        let request = try fixture(after: "3.3.2_1", available: "3.3.2_1", offered: "3.3.2", revision: 1)
        let result = await PackageProvider.upgrade(request)
        XCTAssertEqual(result.outcome, .updated("3.3.2_1"))
    }

    func testCaskUpgradeSkipsRunningAppAndProceedsWhenClosed() async throws {
        let request = try fixture(after: "2.0", available: "2.0", offered: "2.0", cask: true)
        let blocked = await PackageProvider.upgrade(request, runningAppNames: { ["Editor.app"] })
        guard case .skipped(let reason) = blocked.outcome else {
            return XCTFail("Expected running cask upgrade to skip, got \(blocked.outcome)")
        }
        XCTAssertTrue(reason.contains("running"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("started").path))

        let upgraded = await PackageProvider.upgrade(request, runningAppNames: { [] })
        XCTAssertEqual(upgraded.outcome, .updated("2.0"))
    }
}
