import Foundation
import XCTest
@testable import ViperCore

final class StartupInventoryTests: XCTestCase {
    private var root: URL!
    private let manager = FileManager.default

    override func setUpWithError() throws {
        root = manager.temporaryDirectory.appendingPathComponent("viper-startup-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try? manager.removeItem(at: root) }
    }

    private func write(_ name: String, _ plist: [String: Any], in folder: URL) throws {
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: folder.appendingPathComponent(name))
    }

    func testOwnerStatusAndProtectionStayExplicit() throws {
        let user = root.appendingPathComponent("LaunchAgents")
        let local = root.appendingPathComponent("LaunchDaemons")
        try write("com.example.agent.plist", [
            "Label": "com.example.agent",
            "ProgramArguments": ["/usr/local/bin/example"],
            "RunAtLoad": true,
            "KeepAlive": true,
            "AssociatedBundleIdentifiers": ["com.example.app"]
        ], in: user)
        try write("com.unknown.helper.plist", [
            "Label": "com.unknown.helper",
            "Program": "/usr/local/bin/helper"
        ], in: user)
        try write("com.apple.protected.plist", [
            "Label": "com.apple.protected",
            "Disabled": true,
            "KeepAlive": ["SuccessfulExit": false]
        ], in: local)
        let list = "PID\tStatus\tLabel\n123\t0\tcom.example.agent\n-\t0\tcom.other.job\n"
        let disabled = "disabled services = {\n\t\"com.hidden.job\" => disabled\n\t\"com.example.agent\" => enabled\n}\n"
        let report = StartupInventory.read(directories: [
            StartupInventory.Directory(url: user, origin: .user, kind: .launchAgent, systemProtected: false),
            StartupInventory.Directory(url: local, origin: .local, kind: .launchDaemon, systemProtected: true)
        ], launchctlList: list, disabledListing: disabled)
        let agent = try XCTUnwrap(report.items.first { $0.label == "com.example.agent" })
        XCTAssertEqual(agent.owner, "com.example.app")
        XCTAssertEqual(agent.status, .loaded)
        XCTAssertEqual(agent.runAtLoad, true)
        XCTAssertEqual(agent.keepAlive, true)
        XCTAssertFalse(agent.systemProtected)
        XCTAssertEqual(agent.program, "/usr/local/bin/example")
        let unknown = try XCTUnwrap(report.items.first { $0.label == "com.unknown.helper" })
        XCTAssertNil(unknown.owner)
        XCTAssertEqual(unknown.status, .notLoaded)
        let protected = try XCTUnwrap(report.items.first { $0.label == "com.apple.protected" })
        XCTAssertTrue(protected.systemProtected)
        XCTAssertEqual(protected.status, .disabled)
        XCTAssertEqual(protected.keepAlive, true)
        XCTAssertNil(protected.owner)
        XCTAssertTrue(report.statusKnown)
        XCTAssertEqual(report.items.first?.systemProtected, false)
    }

    func testMissingLaunchdListDoesNotInventAStatus() throws {
        let user = root.appendingPathComponent("LaunchAgents")
        try write("com.example.agent.plist", ["Label": "com.example.agent", "RunAtLoad": false], in: user)
        let report = StartupInventory.read(directories: [
            StartupInventory.Directory(url: user, origin: .user, kind: .launchAgent, systemProtected: false)
        ], launchctlList: nil, disabledListing: nil)
        XCTAssertEqual(report.items.first?.status, .unknown)
        XCTAssertFalse(report.statusKnown)
        XCTAssertEqual(report.items.first?.runAtLoad, false)
        XCTAssertNil(report.items.first?.keepAlive)
    }

    func testDisabledListingIgnoresEnabledLines() {
        let text = "\"com.example.agent\" => enabled\n\"com.hidden.job\" => disabled\n"
        XCTAssertEqual(StartupInventory.disabledLabels(text), ["com.hidden.job"])
        XCTAssertEqual(StartupInventory.listedLabels("PID\tStatus\tLabel\n-\t0\tcom.example.agent\n"), ["com.example.agent"])
    }

    func testUnreadablePlistsStayVisibleAndTheListIsBounded() throws {
        let user = root.appendingPathComponent("LaunchAgents")
        try write("com.good.plist", ["Label": "com.good"], in: user)
        try Data("not a plist".utf8).write(to: user.appendingPathComponent("broken.plist"))
        try write("com.also.plist", ["Label": "com.also"], in: user)
        let report = StartupInventory.read(directories: [
            StartupInventory.Directory(url: user, origin: .user, kind: .launchAgent, systemProtected: false)
        ], launchctlList: "", disabledListing: "", limit: 1)
        XCTAssertEqual(report.items.count, 1)
        XCTAssertTrue(report.bounded)
        XCTAssertTrue(report.unavailable.contains { $0.hasSuffix("/broken.plist") })
    }

    func testLoginItemsSettingsLinkIsAllowlisted() {
        let url = ExternalLink.systemSettings(ExternalLink.loginItemsSettings)
        XCTAssertEqual(url?.scheme, "x-apple.systempreferences")
        XCTAssertEqual(url?.absoluteString, "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
        XCTAssertNil(ExternalLink.systemSettings("com.apple.LoginItems-Settings.extension?open=/bin/sh"))
    }

    func testLaunchDaemonsCheckSystemDomainInsteadOfUserLaunchctl() throws {
        let daemons = root.appendingPathComponent("LaunchDaemons")
        try write("com.vendor.active.plist", ["Label": "com.vendor.active"], in: daemons)
        try write("com.vendor.idle.plist", ["Label": "com.vendor.idle"], in: daemons)
        try write("com.vendor.off.plist", ["Label": "com.vendor.off"], in: daemons)
        let sysPrint = """
        system = {
        \tservices = {
        \t\t       0      - \tcom.vendor.active
        \t}
        }
        """
        let sysDisabled = "disabled services = {\n\t\"com.vendor.off\" => disabled\n}\n"
        let report = StartupInventory.read(
            directories: [StartupInventory.Directory(url: daemons, origin: .local, kind: .launchDaemon, systemProtected: true)],
            launchctlList: "",
            disabledListing: "",
            systemLaunchctlList: sysPrint,
            systemDisabledListing: sysDisabled
        )
        XCTAssertTrue(report.systemStatusKnown)
        XCTAssertEqual(report.items.first { $0.label == "com.vendor.active" }?.status, .loaded)
        XCTAssertEqual(report.items.first { $0.label == "com.vendor.idle" }?.status, .notLoaded)
        XCTAssertEqual(report.items.first { $0.label == "com.vendor.off" }?.status, .disabled)

        let missingSystem = StartupInventory.read(
            directories: [StartupInventory.Directory(url: daemons, origin: .local, kind: .launchDaemon, systemProtected: true)],
            launchctlList: "",
            disabledListing: "",
            systemLaunchctlList: nil,
            systemDisabledListing: nil
        )
        XCTAssertFalse(missingSystem.systemStatusKnown)
        XCTAssertEqual(missingSystem.items.first { $0.label == "com.vendor.active" }?.status, .unknown)
    }

    func testSortsBeforeCappingAndFallsBackToAppBundleOwner() throws {
        let user = root.appendingPathComponent("LaunchAgents")
        let local = root.appendingPathComponent("LaunchDaemons")
        let appURL = root.appendingPathComponent("Apps/Tool.app")
        try manager.createDirectory(at: appURL.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: appURL.appendingPathComponent("Contents/MacOS/tool-helper"))
        let infoData = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.vendor.tool"], format: .xml, options: 0)
        try infoData.write(to: appURL.appendingPathComponent("Contents/Info.plist"))

        try write("zz.system.plist", ["Label": "zz.system"], in: local)
        try write("aa.user.plist", ["Label": "aa.user", "ProgramArguments": [appURL.appendingPathComponent("Contents/MacOS/tool-helper").path]], in: user)
        try write("zz.user.plist", ["Label": "zz.user"], in: user)

        let report = StartupInventory.read(
            directories: [
                StartupInventory.Directory(url: local, origin: .local, kind: .launchDaemon, systemProtected: true),
                StartupInventory.Directory(url: user, origin: .user, kind: .launchAgent, systemProtected: false)
            ],
            launchctlList: "",
            disabledListing: "",
            systemLaunchctlList: "services = {\n}\n",
            systemDisabledListing: "",
            limit: 2
        )
        XCTAssertTrue(report.bounded)
        XCTAssertEqual(report.items.map(\.label), ["aa.user", "zz.user"], "User items sorted before capping must not be displaced by earlier protected folders")
        XCTAssertEqual(report.items.first?.owner, "com.vendor.tool")
    }

    func testBTMParserIncludesEnabledLoginItemsAndFlagsRestrictedOutput() {
        let btm = """
        ========================
         Records for UID 501 : UUID
        ========================
         Items:
         #1:
                         Name: Dock Tile Helper
                         Type: dock tile (0x80)
                  Disposition: [enabled, allowed, notified] (0xb)
         #2:
                         Name: Raycast
               Developer Name: Raycast Technologies Inc
                         Type: app (0x2)
                  Disposition: [enabled, allowed, notified] (0xb)
                   Identifier: 2.com.raycast.macos
                          URL: /Applications/Raycast.app
            Bundle Identifier: com.raycast.macos
         #3:
                         Name: Unselected App
                         Type: app (0x2)
                  Disposition: [disabled, disallowed, not notified] (0)
                          URL: /Applications/Other.app
            Bundle Identifier: com.other.app
         #4:
                         Name: Cloud Sync - background tasks
               Developer Name: Sync Inc
                         Type: background tasks (0x2000)
                  Disposition: [enabled, disallowed, notified] (0x9)
                   Identifier: 8192.com.sync.app
                          URL: (null)
        """
        let report = StartupInventory.read(directories: [], launchctlList: "", disabledListing: "", btmListing: btm, uid: 501)
        XCTAssertTrue(report.loginItemsKnown)
        XCTAssertEqual(report.items.map(\.label), ["Cloud Sync - background tasks", "Raycast"])
        let raycast = report.items.first { $0.label == "Raycast" }
        XCTAssertEqual(raycast?.kind, .loginItem)
        XCTAssertEqual(raycast?.status, .loaded)
        XCTAssertEqual(raycast?.owner, "com.raycast.macos")
        XCTAssertEqual(raycast?.location, "/Applications/Raycast.app")
        let sync = report.items.first { $0.label == "Cloud Sync - background tasks" }
        XCTAssertEqual(sync?.status, .disabled)
        XCTAssertEqual(sync?.owner, "Sync Inc")
        XCTAssertEqual(sync?.location, "")

        let restricted = StartupInventory.read(directories: [], launchctlList: "", disabledListing: "", btmListing: nil, uid: 501)
        XCTAssertFalse(restricted.loginItemsKnown)
    }
}
