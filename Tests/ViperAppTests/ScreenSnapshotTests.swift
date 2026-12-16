import SwiftUI
import XCTest
@testable import Viper
@testable import ViperCore

@MainActor
/// Opt-in: renders the main screens to PNGs for a visual check without a running app.
/// `VIPER_SNAPSHOT_DIR=/some/folder swift test --filter ScreenSnapshotTests`
final class ScreenSnapshotTests: XCTestCase {
    func testRenderMainScreens() throws {
        let folder = ProcessInfo.processInfo.environment["VIPER_SNAPSHOT_DIR"]
        try XCTSkipIf(folder == nil, "Set VIPER_SNAPSHOT_DIR to render screenshots.")
        XCTAssertTrue(ViperTypography.registered, "Run bash scripts/prepare-fonts.sh to prepare Switzer")
        let suite = "viper-render-" + UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        var env = AppEnvironment(supportDirectory: root.appendingPathComponent("s"), cachesDirectory: root.appendingPathComponent("c"), defaults: UserDefaults(suiteName: suite)!)
        env.systemIntegration = false
        env.homeDirectory = root
        env.homebrewPrefixes = []
        env.readApplications = { .init(applications: [], searchedFolders: [], unavailableFolders: []) }
        env.commandLineTools = { .init(packages: [], checks: []) }
        env.readSystem = { .init() }
        env.readStartupItems = { .init(items: [], unavailable: [], bounded: false, statusKnown: true) }
        let previous = AppEnvironment.current
        AppEnvironment.current = env
        defer {
            AppEnvironment.current = previous
            env.defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let model = AppModel()
        defer { model.cancelWork() }
        model.capacity = VolumeCapacity(name: "Macintosh HD", totalBytes: 494_000_000_000, availableBytes: 182_000_000_000)
        let out = URL(fileURLWithPath: folder!)
        func shot(_ name: String, width: CGFloat = 1180, height: CGFloat = 800) {
            let view = RootView().environmentObject(model).environment(\.colorScheme, .dark).environment(\.flatLayout, true).frame(width: width, height: height)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return XCTFail(name) }
            XCTAssertNoThrow(try png.write(to: out.appendingPathComponent(name + ".png")))
        }
        shot("1-smartcare-idle")
        shot("1-compact", width: 960, height: 680)
        // Results stage with fabricated findings.
        model.macScan = .fresh()
        for check in MacScanCheck.allCases { model.macScan.phases[check] = .finished }
        let item = { (p: String, b: Int64) in RemovalItem(url: URL(fileURLWithPath: p), kind: .caches, confidence: .exact, reason: "cache", warning: nil, size: b, identity: nil, parentPath: "/x", action: .trash, isRequired: false) }
        let items = [item("/a", 1_200_000_000), item("/b", 340_000_000)]
        model.junk = CleanupState(report: CleanupReport(items: items, kept: [], locations: [], unavailable: [], completedAt: Date()), selection: ["/a", "/b"])
        model.macScan.system = .init(concerns: [MacScanConcern(id: "battery", title: "Battery needs service", detail: "")], missing: [], checkedSignals: 5)
        shot("2-smartcare-results")
        shot("2-compact", width: 960, height: 680)
        model.macScan.phases[.junk] = .running
        model.macScan.phases[.updates] = .running
        model.macScan.phases[.system] = .waiting
        shot("3-smartcare-scanning")
        model.macScan.phases[.junk] = .finished
        model.macScan.phases[.updates] = .failed("Unavailable source")
        model.macScan.phases[.system] = .finished
        shot("3-partial")
        model.smartCare.phase = .finished
        shot("3-complete")
        model.smartCare = SmartCareRun()
        model.macScan = MacScanSession()
        model.page = .leftovers
        shot("4-cleanup-results")
        model.page = .storage
        shot("4-files", width: 960, height: 680)
        model.page = .memory
        shot("5-speed-idle")
        model.page = .updates
        shot("6-applications-updates")
        model.page = .privacy
        shot("7-privacy")
        // Detail pages render in the window, taller than the screen, since the flat layout drops the scroll view.
        model.expandedDetails = [.leftovers, .memory, .storage, .system, .privacy, .updates]
        model.page = .leftovers
        shot("8-cleanup-details", height: 1300)
        model.page = .memory
        model.memory.report = MemoryReport(status: nil, candidates: [], kept: [], smallProcessCount: 0,
                                           smallProcessBytes: 0, otherUserProcesses: 0, sampledAt: Date())
        model.startupItems.report = .init(items: [], unavailable: [], bounded: false, statusKnown: true)
        shot("9-speed-details", height: 1300)
        model.page = .storage
        shot("10-files-details", height: 1100)
        model.page = .system
        shot("11-health-details", height: 1700)
        model.page = .privacy
        shot("12-privacy-details", height: 1500)
        model.page = .updates
        shot("13-updates-details", height: 1100)
        model.page = .uninstaller
        let apps = ["Browser", "Calendar", "Notes", "Terminal", "Video Player"].map {
            InstalledApplication(name: $0, bundleIdentifier: "example." + $0.lowercased(), version: "1.0",
                                 url: root.appendingPathComponent($0 + ".app"), isSystem: false, isAppStore: false)
        }
        model.inventory = .init(applications: apps, searchedFolders: [], unavailableFolders: [])
        model.commandLine = .init(packages: [], checks: [])
        shot("14-uninstaller", width: 960, height: 740)
        let brew = PackageRuntime(manager: .homebrew, executable: root.appendingPathComponent("brew"))
        let npm = PackageRuntime(manager: .npm, executable: root.appendingPathComponent("npm"))
        var packages = InstalledPackages()
        packages.casks[brew.id] = [:]
        packages.formulae[brew.id] = [:]
        packages.npm[npm.id] = [:]
        model.installEnvironment = .init(system: .init(macOSVersion: "15.1.0", appleSilicon: true),
            homebrew: [brew], npm: [npm], packages: packages, applications: [], commands: [:], nodeVersions: [:], checks: [])
        model.catalog = try Catalog.builtIn()
        model.page = .discover
        shot("15-discover", height: 1300)
        model.page = .settings
        shot("16-settings", width: 960, height: 920)
    }
}
