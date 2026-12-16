import Foundation
import XCTest
@testable import ViperCore

final class SparkleDiscoveryTests: XCTestCase {
    private func app(version: String = "1.0") -> InstalledApplication {
        InstalledApplication(name: "Example", bundleIdentifier: "com.example.app", version: version,
                             url: URL(fileURLWithPath: "/Applications/Example.app"), isSystem: false, isAppStore: false)
    }

    private func feed() -> SparkleDiscovery.Feed {
        SparkleDiscovery.Feed(url: URL(string: "https://example.com/appcast.xml")!, publicKeyRecorded: true)
    }

    func testFeedAddressMustBePlainHTTPS() {
        XCTAssertNotNil(SparkleDiscovery.feed(from: ["SUFeedURL": "https://example.com/appcast.xml", "SUPublicEDKey": "abc"]))
        XCTAssertNil(SparkleDiscovery.feed(from: ["SUFeedURL": "http://example.com/appcast.xml"]))
        XCTAssertNil(SparkleDiscovery.feed(from: ["SUFeedURL": "file:///tmp/appcast.xml"]))
        XCTAssertNil(SparkleDiscovery.feed(from: ["SUFeedURL": "https://user:pass@example.com/appcast.xml"]))
        XCTAssertEqual(SparkleDiscovery.feed(from: ["SUFeedURL": "https://example.com/appcast.xml"])?.publicKeyRecorded, false)
    }

    func testNewerCompatibleVersionIsANoticeAndNotAnInstall() throws {
        let xml = """
        <?xml version="1.0"?>
        <rss><channel>
          <item>
            <sparkle:shortVersionString>3.0</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>
            <enclosure url="https://example.com/Example.zip" sparkle:shortVersionString="3.0"/>
          </item>
          <item>
            <sparkle:shortVersionString>2.0</sparkle:shortVersionString>
            <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
          </item>
        </channel></rss>
        """.data(using: .utf8)!
        let items = SparkleDiscovery.appcastItems(xml)
        XCTAssertEqual(items.map(\.version), ["3.0", "2.0"])
        let result = SparkleDiscovery.assess(app: app(), feed: feed(), items: items, macOS: "15.0")
        let notice = try XCTUnwrap(result.notice)
        XCTAssertEqual(notice.available, "2.0")
        XCTAssertEqual(notice.compatibility, .compatible)
        XCTAssertTrue(notice.publicKeyRecorded)
        XCTAssertTrue(result.detail.contains("Info.plist"))
        XCTAssertTrue(result.detail.contains("does not download"))
        XCTAssertTrue(result.succeeded)
        let update = AvailableUpdate(name: "Example", package: "com.example.app", installed: "1.0", available: "2.0",
                                     source: .appUpdater, executable: URL(fileURLWithPath: "/usr/bin/true"), isCask: false, storeURL: nil)
        XCTAssertNil(PackageUpgrade(update))
    }

    func testIncompatibleAndUncomparedVersionsAreNotOffered() {
        let tooNew = SparkleDiscovery.assess(app: app(), feed: feed(), items: [.init(version: "2.0", minimumSystemVersion: "99.0")], macOS: "15.0")
        XCTAssertNil(tooNew.notice)
        XCTAssertTrue(tooNew.detail.contains("requires macOS"))
        XCTAssertTrue(tooNew.succeeded)
        let unknown = SparkleDiscovery.assess(app: app(), feed: feed(), items: [.init(version: "2024b", minimumSystemVersion: nil)], macOS: "15.0")
        XCTAssertNil(unknown.notice)
        XCTAssertTrue(unknown.detail.contains("did not compare"))
        let current = SparkleDiscovery.assess(app: app(version: "2.0"), feed: feed(), items: [.init(version: "2.0", minimumSystemVersion: "14.0")], macOS: "15.0")
        XCTAssertNil(current.notice)
        XCTAssertTrue(current.detail.contains("No newer"))
    }

    func testAMissingVersionListIsAFailedSource() {
        let result = SparkleDiscovery.assess(app: app(), feed: feed(), items: [], macOS: "15.0")
        XCTAssertNil(result.notice)
        XCTAssertFalse(result.succeeded)
        XCTAssertTrue(result.detail.contains("unknown"))
    }
}
