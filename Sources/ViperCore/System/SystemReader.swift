import CoreGraphics
import Darwin
import Foundation
import IOKit.graphics
import IOKit.ps
import Network

public enum SystemReader {
    /// One bounded, read-only snapshot. No subprocess or refresh loop survives completion/cancellation.
    public static func read() async throws -> SystemSnapshot {
        async let profile = readProfile()
        async let activity = sampleCPU()
        async let network = NetworkProbe.read()
        let parsed = try await profile
        let cpu = try await activity
        let path = await network
        try Task.checkCancellation()
        var hardware = parsed.hardware
        hardware.cpuCores = hardware.cpuCores ?? positiveSysctl("hw.physicalcpu")
        if hardware.architecture == nil {
            if let arm = sysctlInteger("hw.optional.arm64") { hardware.architecture = arm == 1 ? "Apple silicon" : "Intel" }
            else if hardware.processor?.localizedCaseInsensitiveContains("Intel") == true { hardware.architecture = "Intel" }
        }
        var software = parsed.software
        software.version = software.version ?? ProcessInfo.processInfo.operatingSystemVersionString
        var battery = parsed.battery
        if let power = internalBattery() {
            if var merged = battery {
                merged.chargePercent = power.chargePercent ?? merged.chargePercent
                merged.isCharging = power.isCharging ?? merged.isCharging
                merged.isCharged = power.isCharged ?? merged.isCharged
                merged.onBatteryPower = power.onBatteryPower ?? merged.onBatteryPower
                merged.minutesToEmpty = power.minutesToEmpty
                merged.minutesToFull = power.minutesToFull
                if merged.condition == .unknown { merged.condition = power.condition }
                battery = merged
            } else { battery = power }
        }
        var storage = parsed.storage
        storage.capacity = try? VolumeCapacity.read(at: URL(fileURLWithPath: "/", isDirectory: true))
        let memory = SystemMemory.readIfAvailable(), pressure = SystemMemory.readPressure()
        var unavailable = parsed.unavailableSources
        if memory == nil { unavailable.append("Memory counters") }
        if pressure == nil { unavailable.append("Memory pressure") }
        if cpu == nil { unavailable.append("CPU activity") }
        if storage.capacity == nil { unavailable.append("Startup volume capacity") }
        if path == .unknown { unavailable.append("Network path") }
        let presence: SystemBatteryPresence = battery != nil ? .present : hardware.isPortable == false ? .absent : .unknown
        if presence == .unknown { unavailable.append("Internal battery") }
        let thermal: SystemThermalState
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermal = .nominal
        case .fair: thermal = .fair
        case .serious: thermal = .serious
        case .critical: thermal = .critical
        @unknown default: thermal = .unknown
        }
        return .init(checkedAt: Date(), hardware: hardware, software: software, batteryPresence: presence, battery: battery,
            memory: memory, memoryPressure: pressure, cpu: cpu, thermal: thermal,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled, displays: displays(from: parsed.displays),
            storage: storage, network: path, unavailableSources: unavailable)
    }

    private static func readProfile() async throws -> SystemHardwareProfile {
        do {
            let output = try await CommandRunner.run(URL(fileURLWithPath: "/usr/sbin/system_profiler"),
                arguments: ["-json", "-detailLevel", "basic", "SPHardwareDataType", "SPPowerDataType", "SPDisplaysDataType", "SPStorageDataType", "SPSoftwareDataType"], timeout: 25)
            guard output.status == 0 else { throw CommandError.failed }
            return try SystemProfileParser.parse(output.data)
        } catch {
            try Task.checkCancellation()
            var result = SystemHardwareProfile()
            result.unavailableSources = ["Hardware profile (macOS couldn't complete the report)"]
            return result
        }
    }

    private static func sampleCPU() async throws -> SystemCPUActivity? {
        guard let before = cpuCounters() else { return nil }
        let start = Date()
        try await Task.sleep(nanoseconds: 400_000_000)
        guard let after = cpuCounters() else { return nil }
        return SystemCPUCounters.activity(before: before, after: after, interval: Date().timeIntervalSince(start))
    }
    private static func cpuCounters() -> SystemCPUCounters? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return nil }
        return .init(user: UInt64(info.cpu_ticks.0), system: UInt64(info.cpu_ticks.1), idle: UInt64(info.cpu_ticks.2), nice: UInt64(info.cpu_ticks.3))
    }

    private static func internalBattery() -> SystemBattery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let battery = battery(from: description) else { continue }
            return battery
        }
        return nil
    }
    /// Public power-source capacities are normally a 100-point charge scale, not original battery capacity.
    static func battery(from description: [String: Any]) -> SystemBattery? {
        guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              SystemProfileParser.boolean(description[kIOPSIsPresentKey]) != false else { return nil }
        let current = SystemProfileParser.nonnegativeInteger(description[kIOPSCurrentCapacityKey])
        let maximum = SystemProfileParser.positiveInteger(description[kIOPSMaxCapacityKey])
        let charge: Int?
        if let current, let maximum, current <= maximum { charge = Int((Double(current) / Double(maximum) * 100).rounded()) }
        else { charge = nil }
        let charging = SystemProfileParser.boolean(description[kIOPSIsChargingKey])
        let state = description[kIOPSPowerSourceStateKey] as? String
        let onBattery: Bool? = state == kIOPSBatteryPowerValue ? true : state == kIOPSACPowerValue ? false : nil
        return .init(chargePercent: charge,
            condition: SystemProfileParser.batteryCondition(description[kIOPSBatteryHealthConditionKey] ?? description[kIOPSBatteryHealthKey]),
            isCharging: charging, isCharged: SystemProfileParser.boolean(description[kIOPSIsChargedKey]), onBatteryPower: onBattery,
            minutesToEmpty: onBattery == true && charging != true ? SystemProfileParser.positiveInteger(description[kIOPSTimeToEmptyKey]) : nil,
            minutesToFull: charging == true ? SystemProfileParser.positiveInteger(description[kIOPSTimeToFullChargeKey]) : nil)
    }

    private static func displays(from profile: [SystemDisplay]) -> [SystemDisplay] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 64), count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success else { return profile }
        let online = Array(ids.prefix(Int(count)))
        let brightness = brightnessReadings()
        var result: [SystemDisplay] = []
        for id in online {
            let builtin = CGDisplayIsBuiltin(id) != 0
            let matching = profile.filter { numericDisplayID($0.id) == id }
            let fallback = profile.filter { $0.builtIn == builtin }
            var display = matching.first ?? (fallback.count == 1 ? fallback.first : nil)
                ?? SystemDisplay(id: String(id), name: builtin ? "Built-in display" : "External display \(result.count + 1)")
            display.id = String(id)
            display.builtIn = builtin; display.main = CGDisplayIsMain(id) != 0
            if display.resolution == nil { display.resolution = "\(CGDisplayPixelsWide(id)) × \(CGDisplayPixelsHigh(id))" }
            if let mode = CGDisplayCopyDisplayMode(id) {
                display.uiResolution = display.uiResolution ?? "\(mode.width) × \(mode.height)"
                if display.refreshRate == nil, mode.refreshRate > 0 { display.refreshRate = "\(Int(mode.refreshRate.rounded())) Hz" }
            }
            if let percent = resolveBrightnessPercent(
                vendor: CGDisplayVendorNumber(id),
                product: CGDisplayModelNumber(id),
                serial: CGDisplaySerialNumber(id),
                ioConnectReadings: brightness
            ) {
                display.brightnessPercent = percent
            }
            result.append(display)
        }
        return result
    }
    struct BrightnessReading: Equatable {
        var vendor: UInt32; var product: UInt32; var serial: UInt32; var percent: Int
    }
    static func resolveBrightnessPercent(
        vendor: UInt32,
        product: UInt32,
        serial: UInt32,
        ioConnectReadings: [BrightnessReading]
    ) -> Int? {
        let matches = ioConnectReadings.filter {
            $0.vendor == vendor && $0.product == product && (serial == 0 || $0.serial == serial)
        }
        guard matches.count == 1 else { return nil }
        return matches[0].percent
    }
    static func validatedBrightnessPercent(_ raw: Float) -> Int? {
        guard raw.isFinite, (0...1).contains(raw) else { return nil }
        return Int((raw * 100).rounded())
    }
    private static func brightnessReadings() -> [BrightnessReading] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var readings: [BrightnessReading] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let info = IODisplayCreateInfoDictionary(service, IOOptionBits(kIODisplayMatchingInfo))?.takeRetainedValue() as? [String: Any],
                  let vendor = info[kDisplayVendorID] as? NSNumber, let product = info[kDisplayProductID] as? NSNumber else { continue }
            var value: Float = 0
            guard IODisplayGetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, &value) == KERN_SUCCESS,
                  let percent = validatedBrightnessPercent(value) else { continue }
            readings.append(.init(vendor: vendor.uint32Value, product: product.uint32Value,
                serial: (info[kDisplaySerialNumber] as? NSNumber)?.uint32Value ?? 0, percent: percent))
        }
        return readings
    }
    private static func numericDisplayID(_ text: String) -> UInt32? {
        text.hasPrefix("0x") ? UInt32(text.dropFirst(2), radix: 16) : UInt32(text)
    }
    private static func sysctlInteger(_ name: String) -> Int32? {
        var value: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }
    private static func positiveSysctl(_ name: String) -> Int? { sysctlInteger(name).flatMap { $0 > 0 ? Int($0) : nil } }
}

private final class NetworkProbe: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "app.viper.system-network")
    private let lock = NSLock()
    private var result: SystemNetwork?
    private var continuation: CheckedContinuation<SystemNetwork, Never>?

    static func read() async -> SystemNetwork {
        let probe = NetworkProbe()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { probe.start($0) }
        } onCancel: { probe.finish(.unknown) }
    }
    private func start(_ next: CheckedContinuation<SystemNetwork, Never>) {
        lock.lock()
        if let result { lock.unlock(); next.resume(returning: result); return }
        continuation = next
        monitor.pathUpdateHandler = { [weak self] path in
            let result: SystemNetwork = path.status != .satisfied ? .offline : path.usesInterfaceType(.wifi) ? .wifi
                : path.usesInterfaceType(.wiredEthernet) ? .ethernet : .other
            self?.finish(result)
        }
        monitor.start(queue: queue)
        lock.unlock()
        queue.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.finish(.unknown) }
    }
    private func finish(_ value: SystemNetwork) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = value
        let next = continuation; continuation = nil
        lock.unlock()
        monitor.cancel()
        next?.resume(returning: value)
    }
}
