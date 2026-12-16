import Foundation

public struct SystemHardware: Sendable, Equatable {
    public var modelName: String?
    public var modelIdentifier: String?
    public var processor: String?
    public var architecture: String?
    public var cpuCores: Int?
    public var performanceCores: Int?
    public var efficiencyCores: Int?
    public var graphics: [SystemGraphics]
    public init(modelName: String? = nil, modelIdentifier: String? = nil, processor: String? = nil,
                architecture: String? = nil, cpuCores: Int? = nil, performanceCores: Int? = nil,
                efficiencyCores: Int? = nil, graphics: [SystemGraphics] = []) {
        self.modelName = modelName; self.modelIdentifier = modelIdentifier; self.processor = processor
        self.architecture = architecture; self.cpuCores = cpuCores; self.performanceCores = performanceCores
        self.efficiencyCores = efficiencyCores; self.graphics = graphics
    }
    public var isPortable: Bool? {
        guard let modelName else { return nil }
        if modelName.localizedCaseInsensitiveContains("MacBook") { return true }
        if ["Mac mini", "Mac Studio", "Mac Pro", "iMac"].contains(where: { modelName.localizedCaseInsensitiveContains($0) }) { return false }
        return nil
    }
}

public struct SystemGraphics: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    public var cores: Int?
    public var metalSupported: Bool?
    public init(name: String, cores: Int? = nil, metalSupported: Bool? = nil) {
        self.name = name; self.cores = cores; self.metalSupported = metalSupported
    }
}

public enum SystemBatteryPresence: Sendable { case present, absent, unknown }
public enum SystemBatteryCondition: String, Sendable {
    case normal = "Normal", serviceRecommended = "Service recommended", reduced = "Reduced capacity", unknown = "Unavailable"
}

public struct SystemBattery: Sendable, Equatable {
    public var chargePercent: Int?
    /// The percentage explicitly reported by macOS, never the charge scale's Max Capacity.
    public var maximumCapacityPercent: Int?
    public var cycles: Int?
    public var condition: SystemBatteryCondition
    public var isCharging: Bool?
    public var isCharged: Bool?
    public var onBatteryPower: Bool?
    public var minutesToEmpty: Int?
    public var minutesToFull: Int?
    public var adapterWatts: Int?
    public init(chargePercent: Int? = nil, maximumCapacityPercent: Int? = nil, cycles: Int? = nil,
                condition: SystemBatteryCondition = .unknown, isCharging: Bool? = nil, isCharged: Bool? = nil,
                onBatteryPower: Bool? = nil, minutesToEmpty: Int? = nil, minutesToFull: Int? = nil, adapterWatts: Int? = nil) {
        self.chargePercent = chargePercent; self.maximumCapacityPercent = maximumCapacityPercent; self.cycles = cycles
        self.condition = condition; self.isCharging = isCharging; self.isCharged = isCharged; self.onBatteryPower = onBatteryPower
        self.minutesToEmpty = minutesToEmpty; self.minutesToFull = minutesToFull; self.adapterWatts = adapterWatts
    }
    public var chargingDescription: String {
        if isCharged == true { return "Fully charged" }
        if isCharging == true { return "Charging" }
        if onBatteryPower == true { return "Using battery" }
        if onBatteryPower == false { return "Plugged in · not charging" }
        return "Power state unavailable"
    }
}

public struct SystemDisplay: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var builtIn: Bool?
    public var main: Bool?
    public var resolution: String?
    public var uiResolution: String?
    public var refreshRate: String?
    public var brightnessPercent: Int?
    public var automaticBrightness: Bool?
    public init(id: String, name: String, builtIn: Bool? = nil, main: Bool? = nil, resolution: String? = nil,
                uiResolution: String? = nil, refreshRate: String? = nil, brightnessPercent: Int? = nil, automaticBrightness: Bool? = nil) {
        self.id = id; self.name = name; self.builtIn = builtIn; self.main = main; self.resolution = resolution
        self.uiResolution = uiResolution; self.refreshRate = refreshRate; self.brightnessPercent = brightnessPercent
        self.automaticBrightness = automaticBrightness
    }
}

public struct SystemStorage: Sendable, Equatable {
    public var capacity: VolumeCapacity?
    public var driveModel: String?
    public var medium: String?
    public var connection: String?
    public var fileSystem: String?
    public var smartStatus: String?
    public init(capacity: VolumeCapacity? = nil, driveModel: String? = nil, medium: String? = nil, connection: String? = nil,
                fileSystem: String? = nil, smartStatus: String? = nil) {
        self.capacity = capacity; self.driveModel = driveModel; self.medium = medium; self.connection = connection
        self.fileSystem = fileSystem; self.smartStatus = smartStatus
    }
}

public struct SystemSoftware: Sendable, Equatable {
    public var version: String?
    public var kernel: String?
    public var uptime: String?
    public var bootMode: String?
    public var integrityProtection: Bool?
    public init(version: String? = nil, kernel: String? = nil, uptime: String? = nil, bootMode: String? = nil,
                integrityProtection: Bool? = nil) {
        self.version = version; self.kernel = kernel; self.uptime = uptime; self.bootMode = bootMode
        self.integrityProtection = integrityProtection
    }
}

public enum SystemThermalState: String, Sendable {
    case nominal = "Normal", fair = "Warm", serious = "High", critical = "Critical", unknown = "Unavailable"
}
public enum SystemNetwork: String, Sendable {
    case wifi = "Wi-Fi", ethernet = "Ethernet", other = "Connected network", offline = "No network connection", unknown = "Unavailable"
}

public struct SystemCPUActivity: Sendable, Equatable {
    public var user: Double
    public var system: Double
    public var idle: Double
    public var interval: TimeInterval
    public var used: Double { min(100, max(0, user + system)) }
    public init(user: Double, system: Double, idle: Double, interval: TimeInterval) {
        self.user = user; self.system = system; self.idle = idle; self.interval = interval
    }
}

public struct SystemSnapshot: Sendable, Equatable {
    public var checkedAt: Date
    public var hardware: SystemHardware
    public var software: SystemSoftware
    public var batteryPresence: SystemBatteryPresence
    public var battery: SystemBattery?
    public var memory: MemoryStatus?
    public var memoryPressure: MemoryPressure?
    public var cpu: SystemCPUActivity?
    public var thermal: SystemThermalState
    public var lowPowerMode: Bool?
    public var displays: [SystemDisplay]
    public var storage: SystemStorage
    public var network: SystemNetwork
    public var unavailableSources: [String]
    public init(checkedAt: Date = Date(), hardware: SystemHardware = .init(), software: SystemSoftware = .init(),
                batteryPresence: SystemBatteryPresence = .unknown, battery: SystemBattery? = nil,
                memory: MemoryStatus? = nil, memoryPressure: MemoryPressure? = nil, cpu: SystemCPUActivity? = nil,
                thermal: SystemThermalState = .unknown, lowPowerMode: Bool? = nil, displays: [SystemDisplay] = [],
                storage: SystemStorage = .init(), network: SystemNetwork = .unknown, unavailableSources: [String] = []) {
        self.checkedAt = checkedAt; self.hardware = hardware; self.software = software; self.batteryPresence = batteryPresence
        self.battery = battery; self.memory = memory; self.memoryPressure = memoryPressure; self.cpu = cpu
        self.thermal = thermal; self.lowPowerMode = lowPowerMode; self.displays = displays; self.storage = storage
        self.network = network; self.unavailableSources = unavailableSources
    }
}

/// Counter math is separate from sampling so resets or missing data cannot masquerade as a CPU spike.
public struct SystemCPUCounters: Sendable, Equatable {
    public var user: UInt64
    public var system: UInt64
    public var idle: UInt64
    public var nice: UInt64
    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64 = 0) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }
    public static func activity(before: Self, after: Self, interval: TimeInterval) -> SystemCPUActivity? {
        guard interval.isFinite, interval > 0, after.user >= before.user, after.system >= before.system,
              after.idle >= before.idle, after.nice >= before.nice else { return nil }
        let user = Double(after.user - before.user) + Double(after.nice - before.nice)
        let system = Double(after.system - before.system), idle = Double(after.idle - before.idle)
        let total = user + system + idle
        guard total > 0 else { return nil }
        return .init(user: user / total * 100, system: system / total * 100, idle: idle / total * 100, interval: interval)
    }
}
