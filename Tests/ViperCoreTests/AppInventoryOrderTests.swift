import Foundation
import XCTest
@testable import ViperCore

final class AppInventoryOrderTests: XCTestCase {
    private func app(_ name: String, id: String? = nil, team: String? = nil, sourceSystem: Bool = false) -> InstalledApplication {
        InstalledApplication(name: name, bundleIdentifier: id, version: "1", url: URL(fileURLWithPath: "/Applications/\(name).app"),
                             isSystem: sourceSystem, isAppStore: false, teamIdentifier: team)
    }

    func testUnknownUseSortsAfterKnownDatesAndIsNotUnused() {
        let old = app("Old", id: "com.old")
        let recent = app("Recent", id: "com.recent")
        let unknown = app("Mystery", id: "com.mystery")
        let facts: (InstalledApplication) -> AppInventoryOrder.Facts = { item in
            let use: AppInventoryOrder.Use
            switch item.name {
            case "Old": use = .known(Date(timeIntervalSince1970: 1_000))
            case "Recent": use = .known(Date(timeIntervalSince1970: 5_000))
            default: use = AppInventoryOrder.use(local: AppUsage())
            }
            return .init(size: .notMeasured, vendor: nil, source: item.sourceLabel, use: use)
        }
        XCTAssertEqual(AppInventoryOrder.use(local: AppUsage()), .unknown)
        let ordered = AppInventoryOrder.sorted([unknown, old, recent], by: .lastUsed, facts: facts)
        XCTAssertEqual(ordered.map(\.name), ["Recent", "Old", "Mystery"])
    }

    func testUnmeasuredSizeIsNotZero() {
        let measured = app("Measured")
        let empty = app("Empty")
        let pending = app("Pending")
        let facts: (InstalledApplication) -> AppInventoryOrder.Facts = { item in
            let size: AppInventoryOrder.Size
            switch item.name {
            case "Measured": size = .bytes(50)
            case "Empty": size = .bytes(0)
            default: size = .notMeasured
            }
            return .init(size: size, vendor: AppInventoryOrder.vendor(of: item), source: item.sourceLabel, use: .unknown)
        }
        XCTAssertNil(AppInventoryOrder.vendor(of: measured))
        let ordered = AppInventoryOrder.sorted([pending, empty, measured], by: .size, facts: facts)
        XCTAssertEqual(ordered.map(\.name), ["Measured", "Empty", "Pending"])
    }

    func testUnknownVendorSortsLast() {
        let signed = app("Signed", id: "com.Vendor.App", team: "TEAM123456")
        let plain = app("Plain", id: "com.plain")
        let facts: (InstalledApplication) -> AppInventoryOrder.Facts = { item in
            .init(size: .notMeasured, vendor: AppInventoryOrder.vendor(of: item), source: item.sourceLabel, use: .unknown)
        }
        XCTAssertEqual(AppInventoryOrder.sorted([plain, signed], by: .vendor, facts: facts).map(\.name), ["Signed", "Plain"])
    }
}
