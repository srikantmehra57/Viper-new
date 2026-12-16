import Foundation
import IOKit.ps
import XCTest
@testable import ViperCore

final class SystemSnapshotTests: XCTestCase {
    private func data(_ value: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: value) }
    private var laptop: [String: Any] {
        ["SPHardwareDataType": [["machine_name": "MacBook Pro", "machine_model": "Mac14,9", "chip_type": "Apple M2 Pro",
          "number_processors": "proc 12:0:8:4", "serial_number": "PRIVATE-SERIAL", "platform_UUID": "PRIVATE-UUID"]],
         "SPPowerDataType": [["sppower_battery_charge_info": ["sppower_battery_state_of_charge": 37, "sppower_battery_is_charging": "FALSE"],
          "sppower_battery_health_info": ["sppower_battery_health_maximum_capacity": "91%", "sppower_battery_cycle_count": 162, "sppower_battery_health": "Good"]]],
         "SPDisplaysDataType": [["sppci_model": "Apple M2 Pro", "sppci_cores": "19", "spdisplays_metal": "spdisplays_supported",
          "spdisplays_ndrvs": [["_name": "Color LCD", "_spdisplays_displayID": "1", "spdisplays_online": "spdisplays_yes",
             "spdisplays_connection_type": "spdisplays_internal", "spdisplays_main": "spdisplays_yes", "_spdisplays_pixels": "3024 x 1964",
             "_spdisplays_resolution": "1512 x 982 @ 120.00Hz", "spdisplays_ambient_brightness": "spdisplays_yes"]]]],
         "SPSoftwareDataType": [["os_version": "macOS fixture", "kernel_version": "Darwin fixture", "uptime": "up 2:3:14:20",
          "boot_mode": "normal_boot", "system_integrity": "integrity_enabled", "user_name": "PRIVATE-ACCOUNT"]]]
    }

    func testAppleSiliconProfileSeparatesChargeFromWearAndParsesCoresAndScreens() throws {
        let profile = try SystemProfileParser.parse(data(laptop))
        XCTAssertEqual(profile.hardware.cpuCores, 12)
        XCTAssertEqual(profile.hardware.performanceCores, 8)
        XCTAssertEqual(profile.hardware.efficiencyCores, 4)
        XCTAssertEqual(profile.hardware.graphics.first?.cores, 19)
        XCTAssertEqual(profile.battery?.chargePercent, 37)
        XCTAssertEqual(profile.battery?.maximumCapacityPercent, 91)
        XCTAssertEqual(profile.battery?.cycles, 162)
        XCTAssertEqual(profile.battery?.condition, .normal)
        XCTAssertEqual(profile.displays.first?.uiResolution, "1512 x 982")
        XCTAssertEqual(profile.displays.first?.refreshRate, "120.00Hz")
        XCTAssertNil(profile.displays.first?.brightnessPercent)
        XCTAssertEqual(profile.software.uptime, "2d 3h 14m")
        XCTAssertEqual(profile.software.integrityProtection, true)
    }

    func testIntelDesktopAndUPSDoNotBecomeAnInternalBattery() throws {
        let profile = try SystemProfileParser.parse(data([
            "SPHardwareDataType": [["machine_name": "Mac mini", "machine_model": "Macmini8,1", "cpu_type": "Intel Core i7", "number_cores": 6, "number_processors": 1]],
            "SPPowerDataType": [["sppower_ups_installed": true]]
        ]))
        XCTAssertEqual(profile.hardware.cpuCores, 6)
        XCTAssertEqual(profile.hardware.isPortable, false)
        XCTAssertNil(profile.hardware.performanceCores)
        XCTAssertNil(profile.battery)
        XCTAssertNil(SystemReader.battery(from: [kIOPSTypeKey: kIOPSUPSType, kIOPSCurrentCapacityKey: 100, kIOPSMaxCapacityKey: 100]))
        XCTAssertNil(SystemReader.battery(from: [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: false]))
        let ambiguousIntel = try SystemProfileParser.parse(data([
            "SPHardwareDataType": [["machine_name": "Mac Pro", "cpu_type": "Intel Xeon", "number_processors": "proc 1:12"]],
            "SPDisplaysDataType": [["sppci_model": "Intel fixture", "spdisplays_metal": "unrecognised metal state"],
                ["sppci_model": "Unsupported fixture", "spdisplays_metal": "spdisplays_not_supported"],
                ["sppci_model": "Unknown fixture", "spdisplays_metal": "spdisplays_metal_unknown"],
                ["sppci_model": "Supported fixture", "spdisplays_metal": "spdisplays_metal3"]]
        ]))
        XCTAssertNil(ambiguousIntel.hardware.cpuCores, "Socket counts must not become core counts; the reader falls back to the kernel")
        XCTAssertNil(ambiguousIntel.hardware.graphics.first?.metalSupported)
        XCTAssertEqual(ambiguousIntel.hardware.graphics.map(\.metalSupported), [nil, false, nil, true])
    }

    func testPublicPowerSourceScaleNeverBecomesMaximumBatteryHealth() throws {
        let battery = try XCTUnwrap(SystemReader.battery(from: [kIOPSTypeKey: kIOPSInternalBatteryType,
            kIOPSCurrentCapacityKey: 48, kIOPSMaxCapacityKey: 100, kIOPSBatteryHealthKey: kIOPSGoodValue,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue, kIOPSIsChargingKey: false,
            kIOPSTimeToEmptyKey: -1, kIOPSTimeToFullChargeKey: 80]))
        XCTAssertEqual(battery.chargePercent, 48)
        XCTAssertNil(battery.maximumCapacityPercent)
        XCTAssertNil(battery.cycles)
        XCTAssertNil(battery.minutesToEmpty)
        XCTAssertNil(battery.minutesToFull)
        XCTAssertEqual(battery.condition, .normal)
    }

    func testInvalidOrUnrecognisedReadingsStayUnknown() throws {
        let profile = try SystemProfileParser.parse(data([
            "SPHardwareDataType": [["machine_name": "MacBook Air", "number_processors": "proc 8:bad:4:4"]],
            "SPPowerDataType": [["sppower_battery_health_info": ["sppower_battery_health_maximum_capacity": "108%",
               "sppower_battery_cycle_count": -2, "sppower_battery_health": "mystery"],
               "sppower_battery_charge_info": ["sppower_battery_state_of_charge": true]]],
            "SPSoftwareDataType": [["system_integrity": "unrecognised", "uptime": "up 1:99:0:0"]]
        ]))
        XCTAssertNil(profile.hardware.cpuCores)
        XCTAssertNil(profile.battery?.maximumCapacityPercent)
        XCTAssertNil(profile.battery?.chargePercent)
        XCTAssertNil(profile.battery?.cycles)
        XCTAssertEqual(profile.battery?.condition, .unknown)
        XCTAssertNil(profile.software.integrityProtection)
        XCTAssertNil(profile.software.uptime)
        XCTAssertThrowsError(try SystemProfileParser.parse(Data("[]".utf8)))
        XCTAssertThrowsError(try SystemProfileParser.parse(Data("not json".utf8)))
    }

    func testCPUDeltasAreNormalisedAndResetsOrZeroSamplesAreUnknown() throws {
        let before = SystemCPUCounters(user: 100, system: 50, idle: 850)
        let after = SystemCPUCounters(user: 125, system: 75, idle: 900)
        let activity = try XCTUnwrap(SystemCPUCounters.activity(before: before, after: after, interval: 0.4))
        XCTAssertEqual(activity.used, 50, accuracy: 0.0001)
        XCTAssertEqual(activity.user + activity.system + activity.idle, 100, accuracy: 0.0001)
        XCTAssertNil(SystemCPUCounters.activity(before: after, after: before, interval: 0.4))
        XCTAssertNil(SystemCPUCounters.activity(before: before, after: before, interval: 0.4))
        XCTAssertNil(SystemCPUCounters.activity(before: before, after: after, interval: .nan))
    }

    func testHighCPUUsageSwapOrCyclesAloneDoNotClaimPoorHealth() {
        let memory = MemoryStatus(total: 16_000_000_000, used: 15_500_000_000, wired: 3_000_000_000,
            compressed: 2_000_000_000, cached: 200_000_000, free: 300_000_000, swapUsed: 7_000_000_000, pressure: .normal)
        let snapshot = SystemSnapshot(batteryPresence: .present,
            battery: .init(chargePercent: 70, maximumCapacityPercent: 79, cycles: 2_000, condition: .normal),
            memory: memory, memoryPressure: .normal, cpu: .init(user: 90, system: 8, idle: 2, interval: 0.4), thermal: .nominal)
        XCTAssertTrue(SystemHealth.concerns(snapshot).isEmpty)
        XCTAssertEqual(SystemHealth.checkedSignals(snapshot), 3)
        XCTAssertEqual(SystemHealth.checkedSignals(.init()), 0)
        XCTAssertTrue(SystemHealth.report(.init()).contains("Health signals could not be confirmed"))
    }

    func testMeasuredWarningsAreKeptDistinctFromCapacityAndUnknowns() {
        let snapshot = SystemSnapshot(software: .init(integrityProtection: false), batteryPresence: .present,
            battery: .init(chargePercent: 12, maximumCapacityPercent: 68, cycles: 901, condition: .serviceRecommended, isCharging: false, onBatteryPower: true),
            memoryPressure: .critical, thermal: .serious,
            storage: .init(capacity: .init(name: "Startup", totalBytes: 100_000, availableBytes: 1_000), smartStatus: "Failing"))
        XCTAssertEqual(Set(SystemHealth.concerns(snapshot).map(\.id)), ["thermal", "memory", "battery-health", "battery-charge", "disk", "storage", "integrity"])
        XCTAssertEqual(SystemHealth.concerns(snapshot).first { $0.id == "disk" }?.severity, .critical)
    }

    func testSharedAPFSVolumesSelectStartupDriveAndNeverSumSpace() throws {
        let profile = try SystemProfileParser.parse(data(["SPStorageDataType": [
            ["mount_point": "/Volumes/External", "size_in_bytes": 2_000, "physical_drive": ["device_name": "External drive"]],
            ["mount_point": "/System/Volumes/Data", "size_in_bytes": 512_000, "physical_drive": ["device_name": "Startup drive", "smart_status": "Verified"]],
            ["mount_point": "/", "size_in_bytes": 512_000, "physical_drive": ["device_name": "Startup drive", "smart_status": "Verified", "medium_type": "ssd"]]
        ]]))
        XCTAssertEqual(profile.storage.driveModel, "Startup drive")
        XCTAssertEqual(profile.storage.smartStatus, "Verified")
        XCTAssertNil(profile.storage.capacity, "Finder-style capacity comes from the one startup volume, not a sum of profiler volume sizes")
    }

    func testMultipleOnlineDisplaysAndUnsupportedBrightnessRemainIndependent() throws {
        let profile = try SystemProfileParser.parse(data(["SPDisplaysDataType": [["sppci_model": "GPU", "spdisplays_ndrvs": [
            ["_name": "Built-in", "_spdisplays_displayID": "1", "spdisplays_online": "spdisplays_yes", "spdisplays_connection_type": "spdisplays_internal"],
            ["_name": "External", "_spdisplays_displayID": "2", "spdisplays_online": "spdisplays_yes", "spdisplays_connection_type": "spdisplays_displayport"],
            ["_name": "Disconnected", "spdisplays_online": "spdisplays_no"]
        ]]]]))
        XCTAssertEqual(profile.displays.map(\.name), ["Built-in", "External"])
        XCTAssertEqual(profile.displays.map(\.builtIn), [true, false])
        XCTAssertTrue(profile.displays.allSatisfy { $0.brightnessPercent == nil })
    }

    func testCopiedReportContainsReadingsButNoRawPersonalIdentifiers() throws {
        let parsed = try SystemProfileParser.parse(data(laptop))
        let report = SystemHealth.report(.init(hardware: parsed.hardware, software: parsed.software, batteryPresence: .present,
            battery: parsed.battery, displays: parsed.displays))
        XCTAssertTrue(report.contains("Maximum capacity: 91%"))
        XCTAssertTrue(report.contains("Charge now: 37%"))
        XCTAssertTrue(report.contains("Brightness: Unavailable"))
        for marker in ["PRIVATE-SERIAL", "PRIVATE-UUID", "PRIVATE-ACCOUNT"] { XCTAssertFalse(report.contains(marker)) }
    }

    func testReportUsesInstalledRAMUnitsAndFinderStorageUnits() {
        let gib: UInt64 = 1 << 30
        let memory = MemoryStatus(total: 16 * gib, used: 10 * gib, wired: 2 * gib,
            compressed: gib, cached: 4 * gib, free: 2 * gib, swapUsed: 0, pressure: .normal)
        let report = SystemHealth.report(.init(memory: memory,
            storage: .init(capacity: .init(name: "Startup", totalBytes: 512_000_000_000, availableBytes: 184_000_000_000))))
        XCTAssertTrue(report.contains("Physical memory: 16 GB"))
        XCTAssertTrue(report.contains("Memory used: 10 GB"))
        XCTAssertTrue(report.contains("Capacity: 512 GB"))
        XCTAssertTrue(report.contains("Available: 184 GB"))
    }

    func testRootVolumeFallsBackToDataVolumePhysicalDriveMetadata() throws {
        let profile = try SystemProfileParser.parse(data(["SPStorageDataType": [
            ["mount_point": "/", "file_system": "APFS"],
            ["mount_point": "/System/Volumes/Data", "file_system": "APFS",
             "physical_drive": ["device_name": "APPLE SSD AP0512Z", "medium_type": "ssd", "protocol": "Apple Fabric", "smart_status": "Verified"]]
        ]]))
        XCTAssertEqual(profile.storage.driveModel, "APPLE SSD AP0512Z")
        XCTAssertEqual(profile.storage.medium, "SSD")
        XCTAssertEqual(profile.storage.connection, "Apple Fabric")
        XCTAssertEqual(profile.storage.smartStatus, "Verified")
    }

    func testBrightnessResolutionUsesSingleIOConnectMatchAndValidatesBounds() {
        let readings = [
            SystemReader.BrightnessReading(vendor: 10, product: 20, serial: 30, percent: 64),
            SystemReader.BrightnessReading(vendor: 11, product: 22, serial: 1, percent: 50),
            SystemReader.BrightnessReading(vendor: 11, product: 22, serial: 2, percent: 75)
        ]
        XCTAssertEqual(SystemReader.resolveBrightnessPercent(vendor: 10, product: 20, serial: 30, ioConnectReadings: readings), 64)
        XCTAssertNil(SystemReader.resolveBrightnessPercent(vendor: 11, product: 22, serial: 0, ioConnectReadings: readings))
        XCTAssertNil(SystemReader.resolveBrightnessPercent(vendor: 99, product: 20, serial: 0, ioConnectReadings: readings))
        XCTAssertEqual(SystemReader.validatedBrightnessPercent(0.375), 38)
        XCTAssertNil(SystemReader.validatedBrightnessPercent(-0.1))
        XCTAssertNil(SystemReader.validatedBrightnessPercent(1.2))
        XCTAssertNil(SystemReader.validatedBrightnessPercent(.nan))
    }
}
