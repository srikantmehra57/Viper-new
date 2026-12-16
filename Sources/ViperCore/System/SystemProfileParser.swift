import Foundation
import CoreFoundation

/// Only allowlisted display fields enter the model; raw profiler dictionaries never reach the app.
public struct SystemHardwareProfile: Sendable, Equatable {
    public var hardware = SystemHardware()
    public var software = SystemSoftware()
    public var battery: SystemBattery?
    public var displays: [SystemDisplay] = []
    public var storage = SystemStorage()
    public var unavailableSources: [String] = []
}

public enum SystemProfileParser {
    public static func parse(_ data: Data) throws -> SystemHardwareProfile {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        var result = SystemHardwareProfile()
        let hardware = entries(root, "SPHardwareDataType").first
        if let hardware {
            let cores = coreCounts(text(hardware["number_processors"]))
            let processor = text(hardware["chip_type"]) ?? text(hardware["cpu_type"])
            result.hardware = .init(modelName: text(hardware["machine_name"]), modelIdentifier: text(hardware["machine_model"]),
                processor: processor, architecture: processor?.hasPrefix("Apple ") == true ? "Apple silicon" : nil,
                cpuCores: positiveInteger(hardware["number_cores"]) ?? cores.total, performanceCores: cores.performance, efficiencyCores: cores.efficiency)
        } else { result.unavailableSources.append("Hardware details") }

        let graphics = entries(root, "SPDisplaysDataType")
        for (gpuIndex, gpu) in graphics.enumerated() {
            if let name = text(gpu["sppci_model"]) {
                result.hardware.graphics.append(.init(name: name, cores: integer(gpu["sppci_cores"]),
                    metalSupported: metal(gpu["spdisplays_metal"])))
            }
            for (index, item) in ((gpu["spdisplays_ndrvs"] as? [[String: Any]]) ?? []).enumerated() {
                if boolean(item["spdisplays_online"]) == false { continue }
                let rawUI = text(item["_spdisplays_resolution"])
                let parts = rawUI?.components(separatedBy: " @ ") ?? []
                let resolution = text(item["_spdisplays_pixels"]) ?? displayResolution(text(item["spdisplays_pixelresolution"]))
                let id = text(item["_spdisplays_displayID"]) ?? "profile-\(gpuIndex)-\(index)"
                result.displays.append(.init(id: id, name: text(item["_name"]) ?? "Display \(result.displays.count + 1)",
                    builtIn: text(item["spdisplays_connection_type"]).map { $0 == "spdisplays_internal" },
                    main: boolean(item["spdisplays_main"]), resolution: resolution,
                    uiResolution: parts.first, refreshRate: parts.count > 1 ? parts[1] : nil,
                    automaticBrightness: boolean(item["spdisplays_ambient_brightness"])))
            }
        }
        if graphics.isEmpty { result.unavailableSources.append("Graphics and display details") }

        let power = entries(root, "SPPowerDataType")
        if let item = power.first(where: { $0["sppower_battery_health_info"] != nil || $0["sppower_battery_charge_info"] != nil }) {
            let health = item["sppower_battery_health_info"] as? [String: Any] ?? [:]
            let charge = item["sppower_battery_charge_info"] as? [String: Any] ?? [:]
            result.battery = .init(chargePercent: percentage(charge["sppower_battery_state_of_charge"]),
                maximumCapacityPercent: percentage(health["sppower_battery_health_maximum_capacity"]),
                cycles: nonnegativeInteger(health["sppower_battery_cycle_count"]), condition: batteryCondition(health["sppower_battery_health"]),
                isCharging: boolean(charge["sppower_battery_is_charging"]), isCharged: boolean(charge["sppower_battery_fully_charged"]))
        }
        if let adapter = power.first(where: { $0["sppower_battery_charger_connected"] != nil }) {
            if let connected = boolean(adapter["sppower_battery_charger_connected"]) { result.battery?.onBatteryPower = !connected }
            result.battery?.adapterWatts = positiveInteger(adapter["sppower_ac_charger_watts"])
        }
        if power.isEmpty { result.unavailableSources.append("Battery health details") }

        let volumes = entries(root, "SPStorageDataType")
        // APFS System and Data share a container. Select one startup volume, never add their capacities,
        // and fall back to /System/Volumes/Data for physical_drive details when / omits them.
        let rootVolume = volumes.first(where: { text($0["mount_point"]) == "/" })
        let dataVolume = volumes.first(where: { text($0["mount_point"]) == "/System/Volumes/Data" })
        if let volume = rootVolume ?? dataVolume {
            let rootDrive = rootVolume?["physical_drive"] as? [String: Any] ?? [:]
            let dataDrive = dataVolume?["physical_drive"] as? [String: Any] ?? [:]
            result.storage = .init(
                driveModel: text(rootDrive["device_name"]) ?? text(dataDrive["device_name"]),
                medium: medium(rootDrive["medium_type"]) ?? medium(dataDrive["medium_type"]),
                connection: text(rootDrive["protocol"]) ?? text(dataDrive["protocol"]),
                fileSystem: text(volume["file_system"]) ?? text(dataVolume?["file_system"]),
                smartStatus: smart(rootDrive["smart_status"]) ?? smart(dataDrive["smart_status"])
            )
        } else { result.unavailableSources.append("Startup drive details") }

        if let software = entries(root, "SPSoftwareDataType").first {
            result.software = .init(version: text(software["os_version"]), kernel: text(software["kernel_version"]),
                uptime: uptime(text(software["uptime"])), bootMode: bootMode(software["boot_mode"]),
                integrityProtection: boolean(software["system_integrity"]))
        } else { result.unavailableSources.append("macOS details") }
        return result
    }

    /// Reject invalid numbers rather than displaying a negative, rounded, or fabricated percentage.
    static func percentage(_ value: Any?) -> Int? {
        guard let number = integer(value), (0...100).contains(number) else { return nil }
        return number
    }
    static func integer(_ value: Any?) -> Int? {
        if let value = value as? String {
            return Int(value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "%", with: ""))
        }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let raw = number.doubleValue
        guard raw.isFinite, raw.rounded() == raw, raw >= Double(Int.min), raw < Double(Int.max) else { return nil }
        return Int(raw)
    }
    static func nonnegativeInteger(_ value: Any?) -> Int? { integer(value).flatMap { $0 >= 0 ? $0 : nil } }
    static func positiveInteger(_ value: Any?) -> Int? { integer(value).flatMap { $0 > 0 ? $0 : nil } }
    static func text(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }
    static func boolean(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue }
        guard let string = text(value)?.lowercased() else { return nil }
        switch string {
        case "true", "yes", "on", "enabled", "spdisplays_yes", "spdisplays_on", "integrity_enabled": return true
        case "false", "no", "off", "disabled", "spdisplays_no", "spdisplays_off", "integrity_disabled": return false
        default: return nil
        }
    }
    static func batteryCondition(_ value: Any?) -> SystemBatteryCondition {
        switch text(value)?.lowercased() {
        case "good", "normal": return .normal
        case "poor", "service recommended", "service battery", "check battery", "replace now", "replace soon": return .serviceRecommended
        case "fair": return .reduced
        default: return .unknown
        }
    }
    private static func entries(_ root: [String: Any], _ name: String) -> [[String: Any]] { root[name] as? [[String: Any]] ?? [] }
    private static func coreCounts(_ value: String?) -> (total: Int?, performance: Int?, efficiency: Int?) {
        guard let value, value.hasPrefix("proc ") else { return (nil, nil, nil) }
        let pieces = value.dropFirst(5).split(separator: ":", omittingEmptySubsequences: false)
        let numbers = pieces.compactMap { Int($0) }
        guard numbers.count == pieces.count else { return (nil, nil, nil) }
        // Older Intel reports encode processor/socket counts differently. Let the live reader use hw.physicalcpu.
        guard numbers.count >= 3 else { return (nil, nil, nil) }
        guard let total = numbers.first, total > 0 else { return (nil, nil, nil) }
        if numbers.count >= 3 {
            let performance = numbers[numbers.count - 2], efficiency = numbers[numbers.count - 1]
            if performance >= 0, efficiency >= 0, performance <= total, efficiency == total - performance {
                return (total, performance, efficiency)
            }
        }
        return (total, nil, nil)
    }
    private static func displayResolution(_ value: String?) -> String? {
        value?.replacingOccurrences(of: "spdisplays_", with: "").replacingOccurrences(of: "Retina", with: " Retina")
    }
    private static func metal(_ value: Any?) -> Bool? {
        guard let value = text(value)?.lowercased() else { return nil }
        if value == "spdisplays_not_supported" || value == "unsupported" { return false }
        if value == "spdisplays_supported" || value == "spdisplays_metal" { return true }
        if value.hasPrefix("spdisplays_metal"), let version = Int(value.dropFirst("spdisplays_metal".count)), version > 0 { return true }
        return nil
    }
    private static func medium(_ value: Any?) -> String? {
        guard let value = text(value) else { return nil }
        return value.lowercased() == "ssd" ? "SSD" : value
    }
    private static func smart(_ value: Any?) -> String? {
        guard let value = text(value) else { return nil }
        if ["verified", "failing"].contains(value.lowercased()) { return value.capitalized }
        return nil
    }
    private static func bootMode(_ value: Any?) -> String? {
        guard let value = text(value) else { return nil }
        switch value { case "normal_boot": return "Normal"; case "safe_boot": return "Safe mode"; default: return nil }
    }
    private static func uptime(_ value: String?) -> String? {
        guard let value else { return nil }
        guard value.hasPrefix("up ") else { return value }
        let components = value.dropFirst(3).split(separator: ":").compactMap { Int($0) }
        guard components.count == 4, components.allSatisfy({ $0 >= 0 }), components[1] < 24,
              components[2] < 60, components[3] < 60 else { return nil }
        return "\(components[0])d \(components[1])h \(components[2])m"
    }
}
