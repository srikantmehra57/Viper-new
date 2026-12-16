#if VIPER_UI_TESTING
import Foundation
import AppKit
@testable import ViperCore

/// Compiled only into the separate UI-test host, never into the SwiftPM app or distribution builds.
/// All state and fake package-manager calls stay inside the test-created directory.
enum UITestEnvironment {
    @MainActor static func configureWindow() {
        DispatchQueue.main.async {
            guard let window = NSApplication.shared.windows.first(where: { $0.identifier?.rawValue == "main" }) else { return }
            if ProcessInfo.processInfo.environment["VIPER_UI_TEST_COMPACT"] == "1" {
                window.setContentSize(CGSize(width: 960, height: 680))
            }
            window.makeKeyAndOrderFront(nil)
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    static func make() -> AppEnvironment {
        let values = ProcessInfo.processInfo.environment
        guard let path = values["VIPER_UI_TEST_ROOT"], let suite = values["VIPER_UI_TEST_SUITE"],
              suite.hasPrefix("viper-ui-tests-"),
              let defaults = UserDefaults(suiteName: suite),
              FileManager.default.fileExists(atPath: URL(fileURLWithPath: path).appendingPathComponent("fixture-marker").path)
        else { fatalError("The UI-test host requires an isolated fixture; it cannot launch with live state.") }
        let root = URL(fileURLWithPath: path, isDirectory: true)
        let support = root.appendingPathComponent("support", isDirectory: true)
        let scenario = values["VIPER_UI_TEST_SCENARIO"] ?? "updates"
        let overview = scenario.hasPrefix("overview")
        let system = scenario.hasPrefix("system")
        let quickTools = scenario.hasPrefix("quick-tools")
        let home = root.appendingPathComponent("Home", isDirectory: true)
        if overview {
            try! FileManager.default.createDirectory(at: home.appendingPathComponent("Documents"), withIntermediateDirectories: true)
            try! Data("Fixture document".utf8).write(to: home.appendingPathComponent("Documents/report.pdf"))
            try! Data("Fixture archive".utf8).write(to: home.appendingPathComponent("backup.zip"))
        }
        let trace = UITestTrace(url: root.appendingPathComponent("calls.txt"))
        let brew = root.appendingPathComponent("bin/brew")
        let npm = root.appendingPathComponent("bin/npm")
        let brewTarget = UpdateCheckTarget(source: .homebrew, identifier: brew.path, name: "Homebrew fixture")
        let npmTarget = UpdateCheckTarget(source: .npm, identifier: npm.path, name: "npm fixture")
        let alpha = AvailableUpdate(name: "Alpha", package: "alpha", installed: "1.0", available: "2.0",
                                    source: .homebrew, executable: brew, isCask: false, storeURL: nil)
        let beta = AvailableUpdate(name: "Beta", package: "beta", installed: "1.0.0", available: "2.0.0",
                                   source: .npm, executable: npm, isCask: false, storeURL: nil)
        let notice = AvailableUpdate(name: "Store App", package: "com.example.store", installed: "1.0", available: "2.0",
                                     source: .appStore, executable: nil, isCask: false,
                                     storeURL: URL(string: "macappstore://itunes.apple.com/app/id1"))
        if defaults.data(forKey: "viper.settings") == nil {
            let settings: [String: Any] = ["theme": overview || system || quickTools ? (values["VIPER_UI_TEST_THEME"] ?? "Space") : "Website", "showMenuBar": false,
                "allowReviewedChanges": scenario != "read-only", "scanFolders": [overview ? home.path : root.path]]
            defaults.set(try! JSONSerialization.data(withJSONObject: settings), forKey: "viper.settings")
        }
        var environment = AppEnvironment(supportDirectory: support, cachesDirectory: root.appendingPathComponent("caches"), defaults: defaults)
        environment.systemIntegration = false
        environment.homeDirectory = home
        environment.temporaryDirectory = root.appendingPathComponent("tmp")
        environment.runningApplications = { [] }
        environment.isKnownApplication = { _ in false }
        environment.trash = { _ in fatalError("UI tests must not move files to the real Trash") }
        environment.trashApplication = { _ in fatalError("UI tests must not remove a real app") }
        environment.uninstallPackage = { _ in fatalError("UI tests must not invoke a real package manager") }
        environment.homebrewPrefixes = []
        environment.resetPermissions = { identifier in
            await trace.record("permissions:" + identifier)
            // Let the UI test inspect busy state before releasing its fake operation.
            for _ in 0..<300 {
                if FileManager.default.fileExists(atPath: root.appendingPathComponent("finish-reset").path) { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            return .success(())
        }
        environment.readApplications = { .init(applications: [], searchedFolders: [], unavailableFolders: []) }
        environment.commandLineTools = { .init(packages: [], checks: []) }
        if scenario.hasPrefix("uninstaller") {
            let url = home.appendingPathComponent("Applications/Fixture App.app")
            try! FileManager.default.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": "com.fixture.app", "CFBundleName": "Fixture App", "CFBundleShortVersionString": "1"]
            try! PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: url.appendingPathComponent("Contents/Info.plist"))
            let fixture = InstalledApplication(name: "Fixture App", bundleIdentifier: "com.fixture.app", version: "1", url: url, isSystem: false, isAppStore: false)
            let preferences = home.appendingPathComponent("Library/Preferences/com.fixture.app.plist")
            try! FileManager.default.createDirectory(at: preferences.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! Data("Fixture settings".utf8).write(to: preferences)
            let trash = root.appendingPathComponent("FixtureTrash")
            try! FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            environment.readApplications = {
                .init(applications: FileManager.default.fileExists(atPath: url.path) ? [fixture] : [], searchedFolders: [url.deletingLastPathComponent().path], unavailableFolders: [])
            }
            environment.trash = { item in
                guard item.path.hasPrefix(home.path + "/") else { fatalError("Only fixture files can be removed") }
                let destination = trash.appendingPathComponent(item.lastPathComponent)
                try FileManager.default.moveItem(at: item, to: destination)
                return destination
            }
            environment.trashApplication = { item in
                guard item == url else { fatalError("Only the fixture app can be removed") }
                await trace.record("uninstall:fixture-app")
                if scenario == "uninstaller-cancelled" { throw CocoaError(.userCancelled) }
                let destination = trash.appendingPathComponent(item.lastPathComponent)
                try FileManager.default.moveItem(at: item, to: destination)
                return destination
            }
            if scenario == "uninstaller-failed-tools" {
                environment.commandLineTools = { throw CocoaError(.fileReadUnknown) }
            }
            // Old hidden-app preferences must not hide the only fixture or reset other settings.
            var settings = try! JSONSerialization.jsonObject(with: defaults.data(forKey: "viper.settings")!) as! [String: Any]
            settings["ignoredApplications"] = ["id:com.fixture.app"]
            settings["allowReviewedChanges"] = scenario != "uninstaller-read-only"
            defaults.set(try! JSONSerialization.data(withJSONObject: settings), forKey: "viper.settings")
        }
        environment.notCovered = { _ in [] }
        environment.readStartupItems = {
            await trace.record("startup:read")
            return .init(items: [], unavailable: [], bounded: false, statusKnown: true)
        }
        if quickTools {
            // Every read the palette can start is faked and traced; mutating handlers already fail closed above.
            environment.scanStorage = { scanned, _, _, _, _ in
                await trace.record("scan:storage")
                return ScanResult(root: scanned, completedAt: Date(), files: 2, logicalBytes: 10, allocatedBytes: 10,
                                  categories: [:], largestFiles: [], largestRootFiles: [], largestFolders: [],
                                  skippedLinks: 0, skippedCloudItems: 0, duplicateHardLinks: 0,
                                  unreadableCount: 0, unreadableExamples: [], omittedVolumes: 0)
            }
            environment.scanJunk = { _ in
                await trace.record("scan:junk")
                return CleanupReport(items: [], kept: [], locations: [], unavailable: [], completedAt: Date())
            }
            environment.scanLeftovers = { _, _, _, _, _, _ in
                await trace.record("scan:leftovers")
                return CleanupReport(items: [], kept: [], locations: [], unavailable: [], completedAt: Date())
            }
        }
        environment.readSystem = {
            await trace.record("system:read")
            if scenario == "system-slow" { try await Task.sleep(nanoseconds: 30_000_000_000) }
            if scenario == "system-failed-refresh", await trace.count("system:read") > 1 { throw CocoaError(.fileReadUnknown) }
            try await Task.sleep(nanoseconds: 100_000_000)
            return systemFixture(scenario)
        }
        environment.copySystemReport = { text in
            try! text.write(to: root.appendingPathComponent("copied-report.txt"), atomically: true, encoding: .utf8)
        }
        environment.checkUpdates = { _, _, _, _, _, retrying, events in
            await trace.record(retrying == nil ? "check:all" : "check:retry:" + retrying!.map { $0.source.rawValue }.sorted().joined(separator: ","))
            if retrying == nil {
                await events(.result(.init(check: .init(target: brewTarget, detail: "Fixture checked", succeeded: true), updates: [alpha])))
                await events(.sourceFinished(.homebrew))
            }
            if scenario.hasSuffix("slow-check") {
                await events(.progress(.npm, "Waiting for fixture source…"))
                try await Task.sleep(nanoseconds: 30_000_000_000)
            }
            if scenario == "offline" && retrying == nil {
                await events(.result(.init(check: .init(target: npmTarget, detail: "Fixture source is offline", succeeded: false))))
            } else {
                await events(.result(.init(check: .init(target: npmTarget, detail: "Fixture checked", succeeded: true), updates: [beta])))
            }
            await events(.sourceFinished(.npm))
            if retrying == nil {
                let store = UpdateCheckTarget(source: .appStore, identifier: "fixture-store", name: "App Store fixture")
                await events(.result(.init(check: .init(target: store, detail: "Unverified fixture notice", succeeded: true), catalogNotices: [notice])))
                await events(.sourceFinished(.appStore))
            }
        }
        environment.upgrade = { upgrade, progress in
            await trace.record("upgrade:" + upgrade.package)
            progress?(.init(phase: .verifying, detail: "Verifying fixture update…"))
            return (.updated(upgrade.toVersion), "Fixture result; no package manager was invoked.")
        }
        if quickTools {
            // The palette never reaches a real review in these scenarios: any mutation call is a
            // bug, recorded in the call trace instead of crashing the host or upgrading for real.
            environment.upgrade = { _, _ in
                await trace.record("unexpected:upgrade")
                return (.failed("Mutations are disabled in this fixture."), "")
            }
            environment.resetPermissions = { _ in
                await trace.record("unexpected:reset")
                return .failure(.failed)
            }
        }
        environment.verifyRecovery = { _, item in
            await trace.record("verify:" + item.request.package)
            return .notCompleted(item.fromVersion)
        }
        if scenario == "recovery", !FileManager.default.fileExists(atPath: support.appendingPathComponent("package-operations.json").path) {
            var item = PackageOperation.Item(update: alpha)!
            item.state = .started
            try! PackageOperationJournal.write(.init(kind: .update, items: [item]), to: support.appendingPathComponent("package-operations.json"))
        }
        return environment
    }

    static func systemFixture(_ scenario: String) -> SystemSnapshot {
        let desktop = scenario == "system-desktop", warnings = scenario == "system-warnings"
        if desktop {
            return .init(hardware: .init(modelName: "Mac mini", modelIdentifier: "Fixture desktop", processor: "Apple M2", architecture: "Apple silicon", cpuCores: 8),
                software: .init(version: "macOS fixture"), batteryPresence: .absent,
                displays: [.init(id: "external", name: "External display", builtIn: false, main: true, resolution: "3840 × 2160", uiResolution: "1920 × 1080", refreshRate: "60 Hz")],
                unavailableSources: ["Memory pressure", "CPU activity", "Startup volume capacity"])
        }
        let gib: UInt64 = 1 << 30
        let memory = MemoryStatus(total: 24 * gib, used: warnings ? 23 * gib : 15 * gib + gib / 5,
            wired: 3 * gib, compressed: gib + 3 * gib / 5, cached: 5 * gib + 4 * gib / 5, free: 3 * gib,
            swapUsed: 2 * gib / 5, pressure: warnings ? .critical : .normal)
        return .init(hardware: .init(modelName: "MacBook Pro", modelIdentifier: "Fixture laptop", processor: "Apple M3 Pro", architecture: "Apple silicon",
            cpuCores: 12, performanceCores: 6, efficiencyCores: 6, graphics: [.init(name: "Apple M3 Pro", cores: 18, metalSupported: true)]),
            software: .init(version: "macOS fixture", kernel: "Darwin fixture", uptime: "2d 4h 18m", bootMode: "Normal", integrityProtection: true),
            batteryPresence: .present, battery: .init(chargePercent: 67, maximumCapacityPercent: warnings ? 68 : 91, cycles: warnings ? 901 : 162,
                condition: warnings ? .serviceRecommended : .normal, isCharging: false, onBatteryPower: true, minutesToEmpty: 248),
            memory: memory, memoryPressure: warnings ? .critical : .normal,
            cpu: .init(user: 12, system: 6, idle: 82, interval: 0.4), thermal: warnings ? .serious : .nominal, lowPowerMode: false,
            displays: [.init(id: "builtin", name: "Built-in Retina display", builtIn: true, main: true, resolution: "3024 × 1964",
                uiResolution: "1512 × 982", refreshRate: "120 Hz", brightnessPercent: 64, automaticBrightness: true),
                .init(id: "external", name: "External display", builtIn: false, main: false, resolution: "3840 × 2160", uiResolution: "1920 × 1080", refreshRate: "60 Hz")],
            storage: .init(capacity: .init(name: "Macintosh HD", totalBytes: 512_000_000_000, availableBytes: warnings ? 25_000_000_000 : 184_200_000_000,
                freeBytes: warnings ? 18_000_000_000 : 161_000_000_000), driveModel: "Apple SSD", medium: "Solid-state drive", connection: "Apple Fabric", fileSystem: "APFS", smartStatus: "Verified"),
            network: .wifi)
    }

    /// Seeds only the separately identified test host. Live builds cannot contain this method.
    @MainActor static func configurePresentation(_ model: AppModel) {
        let values = ProcessInfo.processInfo.environment
        guard let scenario = values["VIPER_UI_TEST_SCENARIO"],
              let path = values["VIPER_UI_TEST_ROOT"] else { return }
        Palette.activate(model.settings.theme)
        if scenario == "quick-tools-layout" {
            let root = URL(fileURLWithPath: path)
            model.capacity = .init(name: "Macintosh HD", totalBytes: 512_000_000_000, availableBytes: 184_200_000_000)
            let brew = PackageRuntime(manager: .homebrew, executable: root.appendingPathComponent("brew"))
            let npm = PackageRuntime(manager: .npm, executable: root.appendingPathComponent("npm"))
            var packages = InstalledPackages()
            packages.casks[brew.id] = [:]
            packages.formulae[brew.id] = [:]
            packages.npm[npm.id] = [:]
            model.installEnvironment = .init(system: .init(macOSVersion: "15.1.0", appleSilicon: true),
                homebrew: [brew], npm: [npm], packages: packages, applications: [], commands: [:], nodeVersions: [:], checks: [])
            model.catalog = try? Catalog.builtIn()
            return
        }
        if scenario.hasPrefix("cleanup") {
            let home = URL(fileURLWithPath: path).appendingPathComponent("Home")
            let folder = home.appendingPathComponent("Library/Caches/com.fixture.kept")
            model.settings.preselectRebuildableItems = scenario == "cleanup-preselect"
            model.junk.report = .init(items: [], kept: [.init(url: folder, reason: "Fixture app is running; this cache was kept.")],
                locations: [folder.deletingLastPathComponent().path], unavailable: [home.appendingPathComponent("Library/Logs").path], completedAt: Date())
            model.leftovers.report = .init(items: [], kept: [.init(url: folder, reason: "App ownership could not be fully checked.")],
                locations: [folder.deletingLastPathComponent().path], unavailable: ["/Applications"], completedAt: Date(), inventoryIncomplete: true)
            return
        }
        if scenario == "privacy" {
            model.inventory = .init(applications: [.init(name: "Fixture App", bundleIdentifier: "com.fixture.app", version: "1",
                url: URL(fileURLWithPath: path).appendingPathComponent("Fixture.app"), isSystem: false, isAppStore: false)], searchedFolders: [], unavailableFolders: [])
            return
        }
        guard scenario.hasPrefix("overview") else { return }
        guard scenario != "overview-empty" else { return }
        let home = URL(fileURLWithPath: path).appendingPathComponent("Home")
        let limited = scenario == "overview-limited"
        model.capacity = VolumeCapacity(name: "Macintosh HD", totalBytes: 512_000_000_000,
                                       availableBytes: limited ? 20_000_000_000 : 184_200_000_000,
                                       freeBytes: limited ? 15_000_000_000 : 161_000_000_000)
        let now = Date()
        let folders: [StoredScanSummary.Folder] = [
            .init(name: "Projects", path: home.appendingPathComponent("Projects").path, files: 21_380, allocatedBytes: 82_400_000_000),
            .init(name: "Movies", path: home.appendingPathComponent("Movies").path, files: 628, allocatedBytes: 58_600_000_000),
            .init(name: "Downloads", path: home.appendingPathComponent("Downloads").path, files: 1_248, allocatedBytes: 31_200_000_000),
            .init(name: "Documents", path: home.appendingPathComponent("Documents").path, files: 9_104, allocatedBytes: 12_800_000_000)
        ]
        model.scanSummary = .init(root: home.path, completedAt: now.addingTimeInterval(-3_600), files: 42_850,
            logicalBytes: 214_800_000_000, allocatedBytes: 206_800_000_000,
            categories: ["Developer files": 82_400_000_000, "Video": 58_600_000_000, "Archives": 31_200_000_000,
                         "Documents": 12_800_000_000, "Applications": 13_600_000_000, "Other files": 8_200_000_000],
            largestFolders: folders, hasLimitedCoverage: limited)
        model.previousScanSummary = .init(root: home.path, completedAt: now.addingTimeInterval(-86_400), files: 41_100,
            logicalBytes: 200_000_000_000, allocatedBytes: 194_000_000_000, categories: [:],
            largestFolders: folders.map { .init(name: $0.name, path: $0.path, files: $0.files, allocatedBytes: max(0, $0.allocatedBytes - ($0.name == "Downloads" ? 6_800_000_000 : 2_000_000_000))) },
            hasLimitedCoverage: limited)
        let brew = home.appendingPathComponent("bin/brew")
        let alpha = AvailableUpdate(name: "Alpha", package: "alpha", installed: "1.0", available: "2.0", source: .homebrew,
                                    executable: brew, isCask: false, storeURL: nil)
        let beta = AvailableUpdate(name: "Beta", package: "beta", installed: "1.0.0", available: "2.0.0", source: .npm,
                                   executable: home.appendingPathComponent("bin/npm"), isCask: false, storeURL: nil)
        let target = UpdateCheckTarget(source: .homebrew, identifier: brew.path, name: "Fixture Homebrew")
        let notice = AvailableUpdate(name: "Store App", package: "com.example.store", installed: "1.0", available: "2.0",
                                    source: .appStore, executable: nil, isCask: false, storeURL: URL(string: "macappstore://itunes.apple.com/app/id1"))
        let report = UpdateReport(updates: [alpha, beta], sources: [.init(target: target, detail: "Fixture checked", succeeded: true)],
            checkedAt: now.addingTimeInterval(scenario == "overview-stale" ? -345_600 : -1_800), catalogNotices: [notice])
        model.updateSummary = UpdateCheckSummary(report: report, ignored: [])
        if scenario != "overview-stale" { model.updateReport = report }
        model.installJournal = [
            .init(date: now.addingTimeInterval(-7_200), appID: "update:raycast", appName: "Raycast", source: "Homebrew", package: "raycast", runtime: brew.path,
                  outcome: "Updated", version: "1.103.0", detail: "Fixture result"),
            .init(date: now.addingTimeInterval(-86_400), appID: "obsidian", appName: "Obsidian", source: "Homebrew", package: "obsidian", runtime: brew.path,
                  outcome: "Installed", version: "1.10.3", detail: "Fixture result"),
            .init(date: now.addingTimeInterval(-172_800), appID: "update:tool", appName: "Example tool", source: "npm", package: "example-tool", runtime: brew.path,
                  outcome: "Failed", version: nil, detail: "Fixture offline failure")
        ]
    }
}

private actor UITestTrace {
    let url: URL
    private var lines = ""
    init(url: URL) { self.url = url }
    func record(_ line: String) {
        lines += line + "\n"
        try! lines.write(to: url, atomically: true, encoding: .utf8)
    }
    func count(_ line: String) -> Int { lines.split(separator: "\n").filter { $0 == line }.count }
}
#endif
