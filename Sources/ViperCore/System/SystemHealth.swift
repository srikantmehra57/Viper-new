import Foundation

public enum SystemHealth {
    public enum Severity: Sendable { case advice, attention, critical }
    public struct Concern: Sendable, Equatable, Identifiable {
        public var id: String
        public var title: String
        public var detail: String
        public var icon: String
        public var severity: Severity
    }

    /// Conclusions require measured evidence. CPU load, swap use, age, and cycle count alone are not faults.
    public static func concerns(_ snapshot: SystemSnapshot) -> [Concern] {
        var result: [Concern] = []
        if snapshot.thermal == .critical || snapshot.thermal == .serious {
            result.append(.init(id: "thermal", title: "Your Mac is under thermal pressure",
                detail: "macOS reports \(snapshot.thermal.rawValue.lowercased()) thermal pressure. Reduce demanding work and keep ventilation clear.",
                icon: "thermometer.medium", severity: snapshot.thermal == .critical ? .critical : .attention))
        }
        if let pressure = snapshot.memoryPressure, pressure != .normal {
            result.append(.init(id: "memory", title: "Memory pressure is \(pressure.rawValue)",
                detail: "macOS is working harder to make memory available. Review apps in Memory before choosing what to quit.",
                icon: "memorychip", severity: pressure == .critical ? .critical : .attention))
        }
        if let battery = snapshot.battery {
            if battery.condition == .serviceRecommended || battery.condition == .reduced {
                result.append(.init(id: "battery-health", title: battery.condition == .serviceRecommended ? "Battery service is recommended" : "Battery capacity is reduced",
                    detail: "This is the condition reported by macOS. Review Battery settings if shorter runtime affects you.",
                    icon: "battery.25", severity: .attention))
            }
            if let charge = battery.chargePercent, charge < 20, battery.onBatteryPower == true, battery.isCharging != true {
                result.append(.init(id: "battery-charge", title: "Battery charge is running low",
                    detail: "\(charge)% remaining at this reading. Connect power when convenient.", icon: "bolt", severity: .advice))
            }
        }
        if snapshot.storage.smartStatus?.lowercased() == "failing" {
            result.append(.init(id: "disk", title: "The startup drive reports a failing check",
                detail: "Back up important files and get the drive evaluated. A capacity reading cannot confirm drive health.",
                icon: "internaldrive", severity: .critical))
        }
        if let capacity = snapshot.storage.capacity, capacity.totalBytes > 0,
           Double(capacity.availableBytes) / Double(capacity.totalBytes) < 0.1 {
            result.append(.init(id: "storage", title: "Startup storage is getting tight",
                detail: "Less than 10% is available. Use Storage to review what is taking space before removing anything.",
                icon: "externaldrive.badge.exclamationmark", severity: .advice))
        }
        if snapshot.software.integrityProtection == false {
            result.append(.init(id: "integrity", title: "System Integrity Protection is off",
                detail: "macOS reports that a system protection is disabled. Viper does not change this setting.",
                icon: "shield.lefthalf.filled", severity: .attention))
        }
        return result
    }

    public static func checkedSignals(_ snapshot: SystemSnapshot) -> Int {
        var count = 0
        if snapshot.thermal != .unknown { count += 1 }
        if snapshot.memoryPressure != nil { count += 1 }
        if snapshot.batteryPresence == .present, snapshot.battery?.condition != nil, snapshot.battery?.condition != .unknown { count += 1 }
        if let capacity = snapshot.storage.capacity, capacity.totalBytes > 0 { count += 1 }
        if snapshot.storage.smartStatus != nil { count += 1 }
        if snapshot.software.integrityProtection != nil { count += 1 }
        return count
    }

    public static func missingReadings(_ snapshot: SystemSnapshot) -> [String] {
        var result = snapshot.unavailableSources
        if snapshot.batteryPresence == .present {
            if snapshot.battery?.maximumCapacityPercent == nil { result.append("Battery maximum capacity") }
            if snapshot.battery?.cycles == nil { result.append("Battery cycle count") }
            if snapshot.battery?.condition == nil || snapshot.battery?.condition == .unknown { result.append("Battery condition") }
        }
        if snapshot.displays.contains(where: { $0.brightnessPercent == nil }) { result.append("Brightness for one or more displays") }
        if snapshot.storage.smartStatus == nil { result.append("Startup drive SMART status") }
        if snapshot.software.integrityProtection == nil { result.append("System Integrity Protection status") }
        return Array(Set(result)).sorted()
    }

    /// Sharing is explicit and restricted to the same allowlisted measurements shown on the page.
    public static func report(_ snapshot: SystemSnapshot) -> String {
        func value(_ value: String?) -> String { value ?? "Unavailable" }
        func number(_ value: Int?) -> String { value.map { String($0) } ?? "Unavailable" }
        func percent(_ value: Int?) -> String { value.map { "\($0)%" } ?? "Unavailable" }
        func yesNo(_ value: Bool?) -> String { value.map { $0 ? "On" : "Off" } ?? "Unavailable" }
        func size(_ count: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(clamping: count), countStyle: .file) }
        func ram(_ count: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(clamping: count), countStyle: .memory) }
        var lines = ["Viper — System snapshot", "Read at: \(snapshot.checkedAt.formatted(date: .complete, time: .standard))",
            "A snapshot of available readings, not a hardware diagnostic.", "", "Hardware",
            "Mac: \(value(snapshot.hardware.modelName))", "Model identifier: \(value(snapshot.hardware.modelIdentifier))",
            "Processor: \(value(snapshot.hardware.processor))", "Architecture: \(value(snapshot.hardware.architecture))",
            "CPU cores: \(number(snapshot.hardware.cpuCores))", "Performance cores: \(number(snapshot.hardware.performanceCores))",
            "Efficiency cores: \(number(snapshot.hardware.efficiencyCores))"]
        for gpu in snapshot.hardware.graphics { lines.append("Graphics: \(gpu.name) · \(number(gpu.cores)) cores · Metal \(yesNo(gpu.metalSupported))") }
        lines += ["", "Activity", "Thermal state: \(snapshot.thermal.rawValue)",
                  "CPU used: " + (snapshot.cpu.map { String(format: "%.1f%% over %.2fs", $0.used, $0.interval) } ?? "Unavailable"),
                  "Memory pressure: \(snapshot.memoryPressure?.rawValue.capitalized ?? "Unavailable")"]
        if let memory = snapshot.memory {
            lines += ["Physical memory: \(ram(memory.total))", "Memory used: \(ram(memory.used))", "Wired: \(ram(memory.wired))",
                "Compressed: \(ram(memory.compressed))", "Cached: \(ram(memory.cached))", "Free: \(ram(memory.free))", "Swap used: \(ram(memory.swapUsed))"]
        } else { lines.append("Memory counters: Unavailable") }
        lines += ["", "Battery & power"]
        if snapshot.batteryPresence == .absent { lines.append("No internal battery on this Mac") }
        else if let battery = snapshot.battery {
            lines += ["Charge now: \(percent(battery.chargePercent))", "Maximum capacity: \(percent(battery.maximumCapacityPercent))",
                "Condition: \(battery.condition.rawValue)", "Cycles: \(number(battery.cycles))", "Power: \(battery.chargingDescription)",
                "Adapter watts: \(number(battery.adapterWatts))", "Low Power Mode: \(yesNo(snapshot.lowPowerMode))"]
            if let time = battery.minutesToEmpty { lines.append("Estimated minutes remaining: \(time)") }
            if let time = battery.minutesToFull { lines.append("Estimated minutes to full: \(time)") }
        } else { lines.append("Internal battery readings: Unavailable") }
        lines += ["", "Displays"]
        for display in snapshot.displays {
            lines += [display.name, "Pixels: \(value(display.resolution))", "UI resolution: \(value(display.uiResolution))",
                "Refresh rate: \(value(display.refreshRate))", "Brightness: \(percent(display.brightnessPercent))",
                "Automatic brightness: \(yesNo(display.automaticBrightness))"]
        }
        lines += ["", "Startup storage", "Drive: \(value(snapshot.storage.driveModel))", "Media: \(value(snapshot.storage.medium))",
            "Connection: \(value(snapshot.storage.connection))", "File system: \(value(snapshot.storage.fileSystem))",
            "SMART: \(value(snapshot.storage.smartStatus))"]
        if let capacity = snapshot.storage.capacity {
            lines += ["Capacity: \(size(UInt64(max(0, capacity.totalBytes))))", "Available: \(size(UInt64(max(0, capacity.availableBytes))))",
                "Purgeable: \(size(UInt64(max(0, capacity.purgeableBytes))))"]
        }
        lines += ["", "macOS & connection", "macOS: \(value(snapshot.software.version))", "Kernel: \(value(snapshot.software.kernel))",
            "Uptime: \(value(snapshot.software.uptime))", "Boot mode: \(value(snapshot.software.bootMode))",
            "System Integrity Protection: \(yesNo(snapshot.software.integrityProtection))", "Network path: \(snapshot.network.rawValue)",
            "Network path status does not verify internet access.", "", "Things to review"]
        let concerns = concerns(snapshot)
        lines += concerns.isEmpty ? [checkedSignals(snapshot) > 0 ? "No concerns in the readings available at this snapshot." : "Health signals could not be confirmed from this snapshot."] : concerns.map { $0.title + ": " + $0.detail }
        lines += ["", "Unavailable measurements"] + missingReadings(snapshot)
        lines += ["CPU temperatures and fan speeds are not included.", "Serial numbers, UUIDs, account names, and network addresses are not included."]
        return lines.joined(separator: "\n")
    }
}
