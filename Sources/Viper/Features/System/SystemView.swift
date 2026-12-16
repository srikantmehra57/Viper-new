import AppKit
import SwiftUI
import ViperCore

struct SystemView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        heading
            .onAppear { model.loadSystemIfNeeded() }
            .onDisappear { model.cancelStandaloneSystemReading() }
        if let message = model.systemState.message {
            NoticeLine(text: message)
                .accessibilityIdentifier("system.message")
        }
        if let snapshot = model.systemState.snapshot {
            SystemIdentityCard(snapshot: snapshot)
            if !SystemHealth.concerns(snapshot).isEmpty { concerns(snapshot) }
            SystemGrid(preferredColumns: [4, 2, 1], minimumCellWidth: 175, spacing: 12) {
                batteryStat(snapshot)
                memoryStat(snapshot)
                processorStat(snapshot)
                storageStat(snapshot)
            }
            SystemGrid {
                batteryPanel(snapshot)
                hardwarePanel(snapshot)
            }
            SystemGrid {
                displaysPanel(snapshot)
                drivePanel(snapshot)
            }
            SystemGrid {
                softwarePanel(snapshot)
                coveragePanel(snapshot)
            }
        } else {
            initialState
        }
    }

    private var heading: some View {
        PageHeading("System report", subtitle: model.systemState.snapshot.map { "Checked " + $0.checkedAt.formatted(date: .abbreviated, time: .shortened) }
                    ?? "Hardware, battery, and health readings.") {
            if model.systemState.snapshot != nil {
                Button { model.copySystemReport() } label: {
                    Label(model.systemState.copied ? "Copied" : "Copy report", systemImage: model.systemState.copied ? "checkmark" : "doc.on.doc")
                }.buttonStyle(ViperButtonStyle(.secondary, compact: true)).accessibilityIdentifier("system.copy")
                    .help("Copies this snapshot without serial numbers, account names, or network addresses.")
            }
            if model.readingSystem {
                ScanPulse()
                Button("Cancel") { model.cancelSystemReading() }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                    .accessibilityIdentifier("system.cancel")
            } else {
                Button { model.refreshSystem() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).accessibilityIdentifier("system.refresh")
            }
        }
    }

    @ViewBuilder private var initialState: some View {
        if model.readingSystem {
            HStack(spacing: 10) {
                ScanPulse()
                Text("Reading hardware and health… The first report can take a few seconds.")
                    .font(.copy).foregroundStyle(Palette.muted)
            }
            .padding(.vertical, 6)
        }
        EmptyPanel(icon: "laptopcomputer",
                   title: model.readingSystem ? "Gathering system snapshot" : "Ready when you are",
                   detail: "Battery condition, memory pressure, processor activity, displays, and storage appear together here. Reading system information doesn’t change your Mac.")
    }

    private func concerns(_ snapshot: SystemSnapshot) -> some View {
        ListSection("Worth a look", detail: "\(SystemHealth.concerns(snapshot).count)") {
            ForEach(SystemHealth.concerns(snapshot)) { concern in
                HStack(alignment: .top, spacing: 12) {
                    Circle().fill(concern.severity == .critical ? Palette.peach : Palette.yellow).frame(width: 6, height: 6).padding(.top, 6)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(concern.title).font(.rowTitle)
                            .accessibilityIdentifier("system.concern." + concern.id)
                        Text(concern.detail).font(.captionText).foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .listRow()
            }
        }
    }

    private func batteryStat(_ snapshot: SystemSnapshot) -> some View {
        SystemStat(title: "Battery capacity", value: snapshot.batteryPresence == .absent ? "No battery" : percentage(snapshot.battery?.maximumCapacityPercent),
            detail: snapshot.batteryPresence == .absent ? "Desktop Mac · mains power" : "\(snapshot.battery?.condition.rawValue ?? "Condition unavailable") · \(snapshot.battery?.cycles.map { "\($0) cycles" } ?? "cycles unavailable")",
            icon: "battery.75", color: batteryColor(snapshot), identifier: "system.battery.capacity")
    }
    private func memoryStat(_ snapshot: SystemSnapshot) -> some View {
        SystemStat(title: "Memory pressure", value: snapshot.memoryPressure?.rawValue.capitalized ?? "Unavailable",
            detail: snapshot.memory.map { "\(size($0.used)) of \(size($0.total)) used" } ?? "Memory counters unavailable",
            icon: "memorychip", color: pressureColor(snapshot.memoryPressure), identifier: "system.memory.pressure")
    }
    private func processorStat(_ snapshot: SystemSnapshot) -> some View {
        SystemStat(title: "Processor activity", value: snapshot.cpu.map { "\(Int($0.used.rounded()))%" } ?? "Unavailable",
            detail: "\(snapshot.thermal.rawValue) thermal state", icon: "cpu", color: thermalColor(snapshot.thermal), identifier: "system.cpu.activity")
    }
    private func storageStat(_ snapshot: SystemSnapshot) -> some View {
        SystemStat(title: "Startup disk free", value: snapshot.storage.capacity.map { bytes($0.availableBytes) } ?? "Unavailable",
            detail: snapshot.storage.capacity.map { "of \(bytes($0.totalBytes)) capacity" } ?? "Capacity couldn’t be read",
            icon: "internaldrive", color: Palette.blue, identifier: "system.storage.available")
    }

    private func batteryPanel(_ snapshot: SystemSnapshot) -> some View {
        SystemPanel("Battery & power", icon: "battery.75") {
            if snapshot.batteryPresence == .absent {
                RowGlyph(symbol: "powerplug", size: 36).padding(.top, 4)
                Text("No internal battery").font(.cardTitle)
                Text("This Mac runs on mains power. Batteries in accessories or a UPS are not its internal battery.")
                    .font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                SystemMetric("Low Power Mode", value: onOff(snapshot.lowPowerMode))
            } else if let battery = snapshot.battery {
                HStack(alignment: .firstTextBaseline) {
                    Text(percentage(battery.chargePercent)).font(.pageTitle).tracking(-0.8).monospacedDigit()
                        .accessibilityIdentifier("system.battery.charge")
                    Text("charge now").font(.smallText).foregroundStyle(Palette.muted)
                    Spacer()
                    Tag(text: battery.condition.rawValue, color: batteryColor(snapshot))
                }
                if let charge = battery.chargePercent { SystemMeter(fraction: Double(charge) / 100, color: Palette.mint).frame(height: 6) }
                Text(battery.chargingDescription).font(.captionText).foregroundStyle(Palette.muted)
                SystemMetric("Maximum capacity", value: percentage(battery.maximumCapacityPercent), identifier: "system.battery.health")
                SystemMetric("Charge cycles", value: battery.cycles.map { $0.formatted() } ?? "Unavailable", identifier: "system.battery.cycles")
                SystemMetric("Power source", value: battery.onBatteryPower.map { $0 ? "Battery" : "Power adapter" } ?? "Unavailable")
                SystemMetric("Low Power Mode", value: onOff(snapshot.lowPowerMode))
                if let watts = battery.adapterWatts { SystemMetric("Adapter rating", value: "\(watts) W") }
                if let minutes = battery.minutesToEmpty { SystemMetric("Time remaining", value: duration(minutes) + " · estimated") }
                if let minutes = battery.minutesToFull { SystemMetric("Time to full", value: duration(minutes) + " · estimated") }
                Text("Charge is how much power is left now. Maximum capacity is how much the battery can hold compared with new. Cycle count alone doesn’t diagnose a battery.")
                    .font(.smallText).foregroundStyle(Palette.faint).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                settingsButton("Battery settings", destination: "com.apple.Battery-Settings.extension")
            } else {
                unavailable("Internal battery readings are unavailable.", detail: "Viper couldn’t confirm a battery reading. This does not mean that its capacity is zero or that it is healthy.")
            }
        }
    }

    private func hardwarePanel(_ snapshot: SystemSnapshot) -> some View {
        SystemPanel("Processor & hardware", icon: "cpu") {
            SystemMetric("Processor", value: snapshot.hardware.processor ?? "Unavailable")
            SystemMetric("Architecture", value: snapshot.hardware.architecture ?? "Unavailable")
            SystemMetric("Model identifier", value: snapshot.hardware.modelIdentifier ?? "Unavailable")
            SystemMetric("CPU cores", value: snapshot.hardware.cpuCores.map(String.init) ?? "Unavailable")
            if let performance = snapshot.hardware.performanceCores, let efficiency = snapshot.hardware.efficiencyCores {
                SystemMetric("Core layout", value: "\(performance) performance · \(efficiency) efficiency")
            }
            ForEach(Array(snapshot.hardware.graphics.enumerated()), id: \.offset) { _, gpu in
                GlowDivider()
                SystemMetric("Graphics", value: gpu.name)
                if let cores = gpu.cores { SystemMetric("GPU cores", value: String(cores)) }
                SystemMetric("Metal support", value: gpu.metalSupported.map { $0 ? "Supported" : "Not supported" } ?? "Unavailable")
            }
            SystemMetric("Thermal state", value: snapshot.thermal.rawValue, color: thermalColor(snapshot.thermal))
            if let activity = snapshot.cpu {
                SystemMetric("CPU activity", value: String(format: "%.1f%%", activity.used))
                Text(String(format: "Sampled over %.2f seconds across all cores.", activity.interval))
                    .font(.smallText).foregroundStyle(Palette.faint)
            }
            Text("Thermal state describes heat pressure. Exact CPU temperatures and fan speeds are unavailable here.")
                .font(.smallText).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func displaysPanel(_ snapshot: SystemSnapshot) -> some View {
        SystemPanel("Displays & brightness", icon: "display") {
            if snapshot.displays.isEmpty {
                unavailable("Display information is unavailable.", detail: "No screen could be read at this snapshot. Refresh after connecting a display.")
            } else {
                ForEach(Array(snapshot.displays.enumerated()), id: \.element.id) { index, display in
                    if index > 0 { GlowDivider().padding(.vertical, 3) }
                    HStack(spacing: 8) {
                        Image(systemName: display.builtIn == true ? "laptopcomputer" : "display").foregroundStyle(Palette.muted)
                        Text(display.name).font(.rowTitle).lineLimit(2)
                        Spacer(minLength: 4)
                        if display.main == true { Tag(text: "Main", color: Palette.blue) }
                    }
                    SystemMetric("Display type", value: display.builtIn.map { $0 ? "Built-in" : "External" } ?? "Unavailable")
                    SystemMetric("Current pixels", value: display.resolution ?? "Unavailable")
                    SystemMetric("UI resolution", value: display.uiResolution ?? "Unavailable")
                    SystemMetric("Refresh rate", value: display.refreshRate ?? "Not reported")
                    SystemMetric("Brightness", value: percentage(display.brightnessPercent), identifier: "system.display.brightness.\(index)")
                    if let brightness = display.brightnessPercent {
                        SystemMeter(fraction: Double(brightness) / 100, color: Palette.blue).frame(height: 6)
                    } else {
                        Text("This display doesn’t expose a brightness reading. Adjust it in Display settings or on the monitor.")
                            .font(.smallText).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
                    }
                    SystemMetric("Automatic brightness", value: onOff(display.automaticBrightness))
                }
                settingsButton("Display settings", destination: "com.apple.Displays-Settings.extension")
            }
        }
    }

    private func drivePanel(_ snapshot: SystemSnapshot) -> some View {
        SystemPanel("Startup drive", icon: "internaldrive") {
            SystemMetric("Drive", value: snapshot.storage.driveModel ?? "Unavailable")
            SystemMetric("Media", value: snapshot.storage.medium ?? "Unavailable")
            SystemMetric("Connection", value: snapshot.storage.connection ?? "Unavailable")
            SystemMetric("File system", value: snapshot.storage.fileSystem ?? "Unavailable")
            SystemMetric("SMART check", value: snapshot.storage.smartStatus ?? "Unavailable",
                color: snapshot.storage.smartStatus == "Failing" ? Palette.peach : nil, identifier: "system.storage.smart")
            Text("SMART is a reported drive check, not a guarantee against hardware failure.")
                .font(.smallText).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func softwarePanel(_ snapshot: SystemSnapshot) -> some View {
        SystemPanel("macOS & connection", icon: "macwindow") {
            SystemMetric("macOS", value: snapshot.software.version ?? "Unavailable")
            SystemMetric("Kernel", value: snapshot.software.kernel ?? "Unavailable")
            SystemMetric("Uptime", value: snapshot.software.uptime ?? "Unavailable", identifier: "system.software.uptime")
            SystemMetric("Boot mode", value: snapshot.software.bootMode ?? "Unavailable")
            SystemMetric("System Integrity Protection", value: onOff(snapshot.software.integrityProtection))
            SystemMetric("Network path", value: snapshot.network.rawValue)
            Text("A connected network path doesn’t confirm internet access. These readings describe this snapshot, not continuous monitoring.")
                .font(.smallText).foregroundStyle(Palette.faint).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            Button("Open System Information") {
                guard AppEnvironment.current.systemIntegration else { return }
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/System Information.app"))
            }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
        }
    }

    private func coveragePanel(_ snapshot: SystemSnapshot) -> some View {
        SystemPanel("About these readings", icon: "info.circle") {
            Text("A system snapshot helps explain your Mac’s current condition. It can’t replace a hardware diagnostic. Nothing is changed, and no readings are sent anywhere.")
                .font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            let missing = SystemHealth.missingReadings(snapshot)
            if !missing.isEmpty {
                Disclosure("\(missing.count) unavailable readings") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(missing, id: \.self) { item in Text("• " + item).font(.smallText).foregroundStyle(Palette.muted) }
                    }.padding(.top, 8)
                }.font(.captionText).accessibilityIdentifier("system.coverage")
            }
            Button("Apple’s hardware diagnostic guide") {
                guard AppEnvironment.current.systemIntegration,
                      let link = ExternalLink.webOrAppStore("https://support.apple.com/en-us/102550") else { return }
                NSWorkspace.shared.open(link)
            }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
        }
    }

    private func settingsButton(_ title: String, destination: String) -> some View {
        Button(title) {
            guard AppEnvironment.current.systemIntegration, let link = ExternalLink.systemSettings(destination) else { return }
            NSWorkspace.shared.open(link)
        }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
    }
    private func unavailable(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.rowTitle).padding(.top, 4)
            Text(detail).font(.captionText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func batteryColor(_ snapshot: SystemSnapshot) -> Color {
        switch snapshot.battery?.condition {
        case .normal: return Palette.mint
        case .serviceRecommended, .reduced: return Palette.yellow
        default: return Palette.muted
        }
    }
    private func pressureColor(_ pressure: MemoryPressure?) -> Color {
        switch pressure { case .normal: return Palette.mint; case .warning: return Palette.yellow; case .critical: return Palette.peach; default: return Palette.muted }
    }
    private func thermalColor(_ thermal: SystemThermalState) -> Color {
        switch thermal { case .nominal: return Palette.mint; case .fair: return Palette.yellow; case .serious, .critical: return Palette.peach; case .unknown: return Palette.muted }
    }
    private func percentage(_ value: Int?) -> String { value.map { "\($0)%" } ?? "Unavailable" }
    private func onOff(_ value: Bool?) -> String { value.map { $0 ? "On" : "Off" } ?? "Unavailable" }
    private func size(_ count: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: count), countStyle: .memory)
    }
    private func duration(_ minutes: Int) -> String { minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m" }
}

private struct SystemIdentityCard: View {
    let snapshot: SystemSnapshot
    private var concerns: [SystemHealth.Concern] { SystemHealth.concerns(snapshot) }
    private var checks: Int { SystemHealth.checkedSignals(snapshot) }
    var body: some View {
        SystemGrid(minimumCellWidth: 310, spacing: 28) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: snapshot.hardware.isPortable == false ? "desktopcomputer" : "laptopcomputer")
                    Text("Hardware").font(.control)
                }.foregroundStyle(Palette.muted)
                Text(snapshot.hardware.modelName ?? "Mac model unavailable")
                    .font(.sheetTitle).tracking(-0.5).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("system.model")
                Text(snapshot.hardware.processor ?? "Processor details unavailable")
                    .font(.rowTitle).foregroundStyle(Palette.muted)
                HStack(spacing: 8) {
                    if let cores = snapshot.hardware.cpuCores { Tag(text: "\(cores) CPU cores") }
                    if let memory = snapshot.memory {
                        Tag(text: ByteCountFormatter.string(fromByteCount: Int64(clamping: memory.total), countStyle: .memory) + " memory")
                    }
                }
                Text(snapshot.software.version ?? "macOS version unavailable").font(.smallText).foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                RowGlyph(symbol: concerns.isEmpty ? (checks > 0 ? "checkmark.shield" : "questionmark.circle") : "exclamationmark.circle",
                         size: 36, tint: concerns.isEmpty ? (checks > 0 ? Palette.mint : Palette.muted) : Palette.yellow)
                Text(concerns.isEmpty ? (checks > 0 ? "Readings look steady" : "Health readings unavailable")
                    : "\(concerns.count) thing\(concerns.count == 1 ? "" : "s") to review")
                    .font(.cardTitle).tracking(-0.2).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("system.summary")
                Text(checks > 0 ? "Based on \(checks) available health signals. Missing readings are listed below."
                     : "Viper couldn’t confirm health signals from this snapshot. Refresh to try again.")
                    .font(.captionText).foregroundStyle(Palette.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                Text("Based on available macOS readings").font(.smallText).foregroundStyle(Palette.faint)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.padding(PageMetrics.cardPadding)
            .background(TileSurface(radius: PageMetrics.cardRadius))
    }
}

private struct SystemStat: View {
    let title: String; let value: String; let detail: String; let icon: String; let color: Color; let identifier: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.control).foregroundStyle(color)
                Text(title).font(.captionText)
            }.foregroundStyle(Palette.muted)
            Text(value).font(.switzer(size: 25, weight: .medium)).tracking(-0.6).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .accessibilityIdentifier(identifier)
            Text(detail).font(.smallText).foregroundStyle(Palette.faint).fixedSize(horizontal: false, vertical: true)
        }.padding(18).frame(maxWidth: .infinity, minHeight: 104, maxHeight: .infinity, alignment: .topLeading)
            .background(TileSurface(radius: PageMetrics.cardRadius))
    }
}

private struct SystemPanel<Content: View>: View {
    let title: String; let icon: String
    @ViewBuilder let content: Content
    init(_ title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title; self.icon = icon; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                RowGlyph(symbol: icon, size: 32)
                Text(title).font(.cardTitle).accessibilityAddTraits(.isHeader)
            }.padding(.bottom, 2)
            content
        }.padding(PageMetrics.cardPadding).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(TileSurface(radius: PageMetrics.cardRadius))
    }
}

private struct SystemMetric: View {
    let title: String; let value: String; var color: Color?; var identifier = ""
    init(_ title: String, value: String, color: Color? = nil, identifier: String = "") {
        self.title = title; self.value = value; self.color = color; self.identifier = identifier
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Text(value).fontWeight(.medium).foregroundStyle(color ?? Palette.ink)
                .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
        }.font(.captionText)
            .padding(.vertical, 1)
            .accessibilityElement(children: .ignore).accessibilityLabel(title + ": " + value)
            .accessibilityIdentifier(identifier)
    }
}

private struct SystemMeter: View {
    let fraction: Double; let color: Color
    var body: some View {
        GeometryReader { geometry in
            FlatTrack(radius: 3).overlay(alignment: .leading) {
                Capsule().fill(color)
                    .frame(width: geometry.size.width * min(1, max(0, fraction)))
            }
            .clipShape(Capsule())
        }.accessibilityHidden(true)
    }
}

/// Deterministic columns avoid long hardware strings forcing the entire dashboard into one column.
private struct SystemGrid: Layout {
    var preferredColumns = [2, 1]
    var minimumCellWidth: CGFloat = 370
    var spacing: CGFloat = 12
    private func columnCount(_ width: CGFloat) -> Int {
        preferredColumns.first { width >= CGFloat($0) * minimumCellWidth + CGFloat($0 - 1) * spacing } ?? 1
    }
    private func rowHeights(_ width: CGFloat, subviews: Subviews) -> [CGFloat] {
        let count = columnCount(width), cellWidth = max(0, (width - CGFloat(count - 1) * spacing) / CGFloat(count))
        return stride(from: 0, to: subviews.count, by: count).map { start in
            (start..<min(start + count, subviews.count)).map { subviews[$0].sizeThatFits(.init(width: cellWidth, height: nil)).height }.max() ?? 0
        }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = max(0, proposal.width ?? 886), heights = rowHeights(width, subviews: subviews)
        return .init(width: width, height: heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * spacing)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let count = columnCount(bounds.width), cellWidth = max(0, (bounds.width - CGFloat(count - 1) * spacing) / CGFloat(count))
        let heights = rowHeights(bounds.width, subviews: subviews)
        var y = bounds.minY
        for index in subviews.indices {
            let row = index / count, column = index % count
            subviews[index].place(at: CGPoint(x: bounds.minX + CGFloat(column) * (cellWidth + spacing), y: y),
                anchor: .topLeading, proposal: .init(width: cellWidth, height: heights[row]))
            if column == count - 1 { y += heights[row] + spacing }
        }
    }
}
