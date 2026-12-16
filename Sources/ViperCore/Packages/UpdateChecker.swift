import Foundation

public enum UpdateSource: String, Sendable, CaseIterable { case homebrew = "Homebrew", npm = "npm", appStore = "App Store", appUpdater = "App updater" }

public struct AvailableUpdate: Identifiable, Sendable {
    public var id: String { source.rawValue + ":" + (executable?.path ?? "") + ":" + package }
    public let name: String
    public let package: String
    public let installed: String
    public let available: String
    public let source: UpdateSource
    public let executable: URL?
    public let isCask: Bool
    public let storeURL: URL?
    public var registryURL: URL? = nil
    /// Packages the new version depends on, for Homebrew items only. Homebrew may install or upgrade these too.
    public var dependencies: [String] = []
    /// The check that produced this offer, stamped by UpdateReport.merge so a later batch can replace it.
    public var checkTarget: UpdateCheckTarget? = nil
}

/// One unit of update checking: a source discovery probe or a single executable/app within it.
public struct UpdateCheckTarget: Hashable, Sendable {
    public let source: UpdateSource
    /// Executable path for Homebrew/npm, application path (InstalledApplication.id) for App Store; nil means discovering the source itself.
    public let identifier: String?
    public let name: String

    public init(source: UpdateSource, identifier: String?, name: String) {
        self.source = source
        self.identifier = identifier
        self.name = name
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.source == rhs.source && lhs.identifier == rhs.identifier }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(source)
        hasher.combine(identifier)
    }
}

public struct SourceCheck: Identifiable, Sendable {
    public var id: String { target.map { $0.source.rawValue + ":" + ($0.identifier ?? "") } ?? name }
    /// Set for checks produced by an update check; inventory coverage rows have no retryable target.
    public let target: UpdateCheckTarget?
    public let name: String
    public let detail: String
    public let succeeded: Bool

    public init(target: UpdateCheckTarget, detail: String, succeeded: Bool) {
        self.target = target
        self.name = target.name
        self.detail = detail
        self.succeeded = succeeded
    }

    public init(name: String, detail: String, succeeded: Bool) {
        self.target = nil
        self.name = name
        self.detail = detail
        self.succeeded = succeeded
    }
}

/// The outcome of checking one target, streamed to the caller as soon as it finishes.
public struct UpdateCheckBatch: Sendable {
    public let check: SourceCheck
    public var updates: [AvailableUpdate] = []
    public var catalogNotices: [AvailableUpdate] = []
    /// Sparkle feed notices. These are not confirmed updates and are not downloaded.
    public var updaterNotices: [AppUpdaterNotice] = []

    public init(check: SourceCheck, updates: [AvailableUpdate] = [], catalogNotices: [AvailableUpdate] = [], updaterNotices: [AppUpdaterNotice] = []) {
        self.check = check
        self.updates = updates
        self.catalogNotices = catalogNotices
        self.updaterNotices = updaterNotices
    }
}

public enum UpdateCheckEvent: Sendable {
    case progress(UpdateSource, String)
    case result(UpdateCheckBatch)
    case sourceFinished(UpdateSource)
}

public struct UpdateReport: Sendable {
    public var updates: [AvailableUpdate]
    public var sources: [SourceCheck]
    public var checkedAt: Date
    /// Third-party apps that are neither App Store receipts nor Homebrew cask apps.
    public var notCovered: [String]
    /// Public catalog notices are not evidence that the account can install an update.
    public var catalogNotices: [AvailableUpdate]
    /// Newer Sparkle feed versions. Opening the app is the only action; the enclosure is not downloaded.
    public var updaterNotices: [AppUpdaterNotice]

    public init(updates: [AvailableUpdate] = [], sources: [SourceCheck] = [], checkedAt: Date = Date(), notCovered: [String] = [], catalogNotices: [AvailableUpdate] = [], updaterNotices: [AppUpdaterNotice] = []) {
        self.updates = updates
        self.sources = sources
        self.checkedAt = checkedAt
        self.notCovered = notCovered
        self.catalogNotices = catalogNotices
        self.updaterNotices = updaterNotices
    }

    /// Folds a finished target's outcome into the report. The batch is authoritative for its target even when
    /// empty or failed, so earlier offers it produced are removed before the new results are inserted.
    public mutating func merge(_ batch: UpdateCheckBatch) {
        if let index = sources.firstIndex(where: { $0.id == batch.check.id }) {
            sources[index] = batch.check
        } else {
            sources.append(batch.check)
        }
        /// True when an earlier offer was produced by this batch's target. Stamped values match exactly;
        /// unstamped Homebrew/npm values match by source and executable so seeded reports still retire.
        func producedByTarget(_ offer: AvailableUpdate) -> Bool {
            guard let target = batch.check.target else { return false }
            if let stamped = offer.checkTarget { return stamped == target }
            guard let identifier = target.identifier, target.source == .homebrew || target.source == .npm else { return false }
            return offer.source == target.source && offer.executable?.path == identifier
        }
        let incoming = batch.updates.map { offer -> AvailableUpdate in var stamped = offer; stamped.checkTarget = batch.check.target; return stamped }
        let incomingIDs = Set(incoming.map(\.id))
        updates.removeAll { producedByTarget($0) || incomingIDs.contains($0.id) }
        updates += incoming
        updates.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let incomingNotices = batch.catalogNotices.map { offer -> AvailableUpdate in var stamped = offer; stamped.checkTarget = batch.check.target; return stamped }
        let incomingNoticeIDs = Set(incomingNotices.map(\.id))
        catalogNotices.removeAll { producedByTarget($0) || incomingNoticeIDs.contains($0.id) }
        catalogNotices += incomingNotices
        catalogNotices.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let incomingUpdaters = Set(batch.updaterNotices.map(\.id))
        updaterNotices.removeAll {
            incomingUpdaters.contains($0.id) || (batch.check.target?.source == .appUpdater && $0.appURL.path == batch.check.target?.identifier)
        }
        updaterNotices += batch.updaterNotices
        updaterNotices.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Targets whose latest check did not succeed; these can be retried without rechecking the rest.
    public var failedTargets: Set<UpdateCheckTarget> { Set(sources.filter { !$0.succeeded }.compactMap(\.target)) }
}

public enum UpdateChecker {
    /// One source's share of a check: preset results emit first, then targets run one at a time.
    struct UpdateCheckLane: Sendable {
        let source: UpdateSource
        var preset: [UpdateCheckBatch] = []
        var targets: [UpdateCheckTarget] = []
        /// Nanoseconds slept between consecutive targets; paces rate-limited catalogs.
        var spacing: UInt64 = 0
    }

    /// Runs lanes concurrently but targets within a lane sequentially, streaming events as they happen.
    static func run(_ lanes: [UpdateCheckLane],
                    events: @escaping @Sendable (UpdateCheckEvent) async -> Void,
                    check: @escaping @Sendable (UpdateCheckTarget, _ progress: @escaping @Sendable (String) async -> Void) async throws -> UpdateCheckBatch) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for lane in lanes {
                group.addTask {
                    for batch in lane.preset { await events(.result(batch)) }
                    for (index, target) in lane.targets.enumerated() {
                        do {
                            try Task.checkCancellation()
                            if index > 0 { try await Task.sleep(nanoseconds: lane.spacing) }
                            let batch = try await check(target) { await events(.progress(lane.source, $0)) }
                            await events(.result(batch))
                        } catch is CancellationError {
                            let detail = "Not checked because the check was cancelled. Its update status is unknown."
                            for remaining in lane.targets[index...] {
                                await events(.result(.init(check: .init(target: remaining, detail: detail, succeeded: false))))
                            }
                            throw CancellationError()
                        } catch {
                            await events(.result(.init(check: .init(target: target, detail: error.localizedDescription, succeeded: false))))
                        }
                    }
                    await events(.sourceFinished(lane.source))
                }
            }
            try await group.waitForAll()
        }
    }

    /// Decides what each enabled source will check. Nil source arguments mean the source is off; nil `retrying` means a full check.
    static func plan(homebrew: [URL]?, npm: [URL]?, appStoreApps: [InstalledApplication]?, appUpdaterApps: [InstalledApplication]? = nil, retrying: Set<UpdateCheckTarget>?) -> [UpdateCheckLane] {
        var lanes: [UpdateCheckLane] = []
        if let homebrew {
            var lane = UpdateCheckLane(source: .homebrew)
            if homebrew.isEmpty {
                lane.preset = [.init(check: .init(target: .init(source: .homebrew, identifier: nil, name: "Homebrew"),
                                                detail: "Not installed in a supported location.", succeeded: false))]
            } else {
                lane.targets = homebrew.map { .init(source: .homebrew, identifier: $0.path, name: "Homebrew · \($0.deletingLastPathComponent().path)") }
            }
            lanes.append(lane)
        }
        if let npm {
            var lane = UpdateCheckLane(source: .npm)
            if npm.isEmpty {
                lane.preset = [.init(check: .init(target: .init(source: .npm, identifier: nil, name: "npm"),
                                                detail: "Not found in supported global or nvm locations.", succeeded: false))]
            } else {
                lane.targets = npm.map { .init(source: .npm, identifier: $0.path, name: "npm · \($0.deletingLastPathComponent().path)") }
            }
            lanes.append(lane)
        }
        if let appStoreApps {
            var lane = UpdateCheckLane(source: .appStore, spacing: 3_100_000_000)
            if appStoreApps.isEmpty {
                lane.preset = [.init(check: .init(target: .init(source: .appStore, identifier: nil, name: "App Store"),
                                                detail: "No apps with an App Store receipt were found in the application folders checked.", succeeded: true))]
            } else {
                lane.targets = appStoreApps.map { .init(source: .appStore, identifier: $0.id, name: "\($0.name) · App Store") }
            }
            lanes.append(lane)
        }
        if let appUpdaterApps {
            var lane = UpdateCheckLane(source: .appUpdater, spacing: 200_000_000)
            let capped = Array(appUpdaterApps.prefix(SparkleDiscovery.checkLimit))
            if appUpdaterApps.isEmpty {
                lane.preset = [.init(check: .init(target: .init(source: .appUpdater, identifier: nil, name: "App updater"),
                                                detail: "No installed apps advertise an HTTPS Sparkle feed.", succeeded: true))]
            } else {
                lane.targets = capped.map { .init(source: .appUpdater, identifier: $0.id, name: "\($0.name) · App updater") }
                if appUpdaterApps.count > capped.count {
                    lane.preset = [.init(check: .init(target: .init(source: .appUpdater, identifier: nil, name: "Other app updaters"),
                                                    detail: "\(appUpdaterApps.count - capped.count) more apps advertise a feed and were not checked. Open them to use their own updater.", succeeded: true))]
                }
            }
            lanes.append(lane)
        }
        guard let retrying else { return lanes }
        return lanes.compactMap { lane in
            let wanted = retrying.filter { $0.source == lane.source }
            guard !wanted.isEmpty else { return nil }
            // A retried discovery target re-plans the whole source.
            guard !wanted.contains(where: { $0.identifier == nil }) else { return lane }
            var retried = UpdateCheckLane(source: lane.source, spacing: lane.spacing)
            retried.targets = lane.targets.filter { wanted.contains($0) }
            retried.preset = wanted.filter { $0.identifier != nil && !lane.targets.contains($0) }
                .sorted { ($0.identifier ?? "") < ($1.identifier ?? "") }
                .map { .init(check: .init(target: $0, detail: "No longer found at \($0.identifier ?? "the original location"). Its update status is unknown.", succeeded: false)) }
            return retried
        }
    }

    public static func check(homebrew: Bool, npm: Bool, appStore: Bool, appUpdaters: Bool = true, applications: [InstalledApplication],
                             retrying: Set<UpdateCheckTarget>? = nil,
                             events: @escaping @Sendable (UpdateCheckEvent) async -> Void) async throws {
        let participates: (UpdateSource) -> Bool = { source in retrying == nil || retrying!.contains { $0.source == source } }
        let brews = homebrew && participates(.homebrew) ? brewExecutables() : nil
        // npm detection needs the shell PATH (e.g. an npm in ~/.local/bin), so it is refreshed first.
        if npm && participates(.npm) { await ShellEnvironment.refresh() }
        let npms = npm && participates(.npm) ? npmExecutables() : nil
        let storeApps = appStore && participates(.appStore) ? applications.filter { $0.isAppStore && !$0.isSystem } : nil
        let updaterApps = appUpdaters && participates(.appUpdater) ? applications.filter { !$0.isSystem && SparkleDiscovery.readFeed(at: $0.url) != nil } : nil
        let lanes = plan(homebrew: brews, npm: npms, appStoreApps: storeApps, appUpdaterApps: updaterApps, retrying: retrying)
        let appsByID = Dictionary(applications.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        try await run(lanes, events: events) { target, progress in
            switch target.source {
            case .homebrew:
                guard let path = target.identifier else { throw CommandError.failed }
                return try await checkHomebrew(URL(fileURLWithPath: path), target: target, progress: progress)
            case .npm:
                guard let path = target.identifier else { throw CommandError.failed }
                return try await checkNpm(URL(fileURLWithPath: path), target: target, progress: progress)
            case .appStore:
                guard let identifier = target.identifier, let app = appsByID[identifier] else { throw CommandError.failed }
                return try await checkAppStore(app, target: target, progress: progress)
            case .appUpdater:
                guard let identifier = target.identifier, let app = appsByID[identifier] else { throw CommandError.failed }
                return try await checkSparkle(app, target: target, progress: progress)
            }
        }
    }

    /// Third-party apps that are neither App Store receipts nor Homebrew cask apps.
    public static func notCovered(applications: [InstalledApplication]) -> [String] {
        let caskApps = UninstallPlanner.homebrewAppNames(prefixes: brewExecutables().map { $0.deletingLastPathComponent().deletingLastPathComponent() })
        return applications.filter { app in
            !app.isSystem && !app.isAppStore && app.bundleIdentifier != nil && !caskApps.contains(app.url.lastPathComponent) && SparkleDiscovery.readFeed(at: app.url) == nil
        }.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// One Homebrew installation: refresh, list outdated packages, then annotate dependencies.
    private static func checkHomebrew(_ executable: URL, target: UpdateCheckTarget, progress: @Sendable (String) async -> Void) async throws -> UpdateCheckBatch {
        do {
            await progress("Refreshing Homebrew’s package list…")
            let refresh = try await CommandRunner.run(executable, arguments: ["update"], timeout: 120)
            guard refresh.status == 0 else { throw CommandError.failed }
            await progress("Checking Homebrew apps and tools…")
            let result = try await CommandRunner.run(executable, arguments: ["outdated", "--json=v2", "--greedy"])
            guard result.status == 0 else { throw CommandError.failed }
            let found = try parseBrew(result.data, executable: executable)
            let dependencies = await brewDependencies(for: found, executable: executable)
            let updates = found.map { var update = $0; update.dependencies = dependencies[$0.package] ?? []; return update }
            return .init(check: .init(target: target, detail: "Checked installed formulae and casks, including apps with their own updater. Pinned formulae are excluded.", succeeded: true), updates: updates)
        } catch is CancellationError { throw CancellationError() }
        catch { return .init(check: .init(target: target, detail: error.localizedDescription, succeeded: false)) }
    }

    /// One npm installation: resolve its registry, then list outdated top-level globals.
    private static func checkNpm(_ executable: URL, target: UpdateCheckTarget, progress: @Sendable (String) async -> Void) async throws -> UpdateCheckBatch {
        do {
            await progress("Checking global npm tools…")
            let registry = try await PackageProvider.npmRegistry(for: .init(manager: .npm, executable: executable))
            let output = try await CommandRunner.run(executable, arguments: ["outdated", "--global", "--json", "--depth=0"])
            // npm exits 1 when updates exist. Validate the JSON as well as the exit status.
            guard [0, 1].contains(output.status) else { throw CommandError.failed }
            let updates = try parseNpm(output.data, executable: executable, registryURL: registry)
            return .init(check: .init(target: target, detail: "Checked top-level global packages against \(registry.absoluteString). Project dependencies are excluded.", succeeded: true), updates: updates)
        } catch is CancellationError { throw CancellationError() }
        catch { return .init(check: .init(target: target, detail: error.localizedDescription, succeeded: false)) }
    }

    /// One App Store app against Apple's public catalog.
    private static func checkAppStore(_ app: InstalledApplication, target: UpdateCheckTarget, progress: @Sendable (String) async -> Void) async throws -> UpdateCheckBatch {
        do {
            await progress("Checking \(app.name) in Apple’s catalog…")
            let result = try await checkStore(app)
            return .init(check: .init(target: target, detail: result.detail, succeeded: true), catalogNotices: result.notice.map { [$0] } ?? [])
        } catch is CancellationError { throw CancellationError() }
        catch { return .init(check: .init(target: target, detail: "Couldn’t match or reach this app in Apple’s catalog. Its update status is unknown.", succeeded: false)) }
    }

    /// Reads one app’s Sparkle feed. The enclosure URL is ignored; the app’s own updater is the install path.
    private static func checkSparkle(_ app: InstalledApplication, target: UpdateCheckTarget, progress: @Sendable (String) async -> Void) async throws -> UpdateCheckBatch {
        guard let feed = SparkleDiscovery.readFeed(at: app.url) else {
            return .init(check: .init(target: target, detail: "This app no longer advertises an HTTPS Sparkle feed. Its update status is unknown.", succeeded: false))
        }
        do {
            await progress("Reading \(app.name)’s update feed…")
            var request = URLRequest(url: feed.url, cachePolicy: .reloadIgnoringLocalCacheData)
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()
            guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 1_000_000 else { throw CommandError.failed }
            let assessed = SparkleDiscovery.assess(app: app, feed: feed, items: SparkleDiscovery.appcastItems(data), macOS: currentMacOSVersion)
            return .init(check: .init(target: target, detail: assessed.detail, succeeded: assessed.succeeded), updaterNotices: assessed.notice.map { [$0] } ?? [])
        } catch is CancellationError { throw CancellationError() }
        catch {
            return .init(check: .init(target: target, detail: "The update feed could not be read. \(app.name)’s update status is unknown. The feed address came from the app’s Info.plist.", succeeded: false))
        }
    }

    public static func brewExecutables() -> [URL] { existing(["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]) }
    public static func npmExecutables() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var paths = ["/opt/homebrew/bin/npm", "/usr/local/bin/npm", home.appendingPathComponent(".volta/bin/npm").path, home.appendingPathComponent(".local/bin/npm").path]
        let versions = home.appendingPathComponent(".nvm/versions/node")
        if let children = try? FileManager.default.contentsOfDirectory(at: versions, includingPropertiesForKeys: nil) {
            paths += children.map { $0.appendingPathComponent("bin/npm").path }
        }
        // Any other npm the user's shell puts on PATH (for example a bundled Node in ~/.local/bin).
        paths += ShellEnvironment.path.map { URL(fileURLWithPath: $0).appendingPathComponent("npm").path }
        return existing(paths)
    }
    private static func existing(_ paths: [String]) -> [URL] {
        var seen = Set<String>()
        return paths.compactMap {
            let url = URL(fileURLWithPath: $0)
            guard FileManager.default.isExecutableFile(atPath: $0), seen.insert(url.resolvingSymlinksInPath().path).inserted else { return nil }
            return url
        }
    }

    /// One batched `brew info` per package kind. A failure only drops the dependency hints, never the update list.
    static func brewDependencies(for updates: [AvailableUpdate], executable: URL) async -> [String: [String]] {
        var result: [String: [String]] = [:]
        for (names, flag) in [(updates.filter { !$0.isCask }.map(\.package), "--formula"), (updates.filter(\.isCask).map(\.package), "--cask")] where !names.isEmpty {
            guard let output = try? await CommandRunner.run(executable, arguments: ["info", "--json=v2", flag] + names, timeout: 90, includeErrors: true),
                  output.status == 0 else { continue }
            for (name, deps) in parseBrewDependencies(output.data) { result[name] = deps }
        }
        return result
    }

    static func parseBrewDependencies(_ data: Data) -> [String: [String]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var result: [String: [String]] = [:]
        for item in root["formulae"] as? [[String: Any]] ?? [] {
            if let name = item["name"] as? String { result[name] = item["dependencies"] as? [String] ?? [] }
        }
        for item in root["casks"] as? [[String: Any]] ?? [] {
            guard let token = item["token"] as? String else { continue }
            let dependsOn = item["depends_on"] as? [String: Any] ?? [:]
            result[token] = (dependsOn["formula"] as? [String] ?? []) + (dependsOn["cask"] as? [String] ?? [])
        }
        return result
    }

    public static func parseBrew(_ data: Data, executable: URL) throws -> [AvailableUpdate] {
        struct Item: Decodable { let name: String; let installed_versions: [String]; let current_version: String; let pinned: Bool? }
        struct Payload: Decodable { let formulae: [Item]; let casks: [Item] }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        return [(payload.formulae, false), (payload.casks, true)].flatMap { items, cask in
            items.filter { $0.pinned != true && safePackage($0.name, npm: false) }.map {
                .init(name: $0.name, package: $0.name, installed: $0.installed_versions.joined(separator: ", "), available: $0.current_version, source: .homebrew, executable: executable, isCask: cask, storeURL: nil)
            }
        }
    }

    public static func parseNpm(_ data: Data, executable: URL, registryURL: URL? = nil) throws -> [AvailableUpdate] {
        struct Item: Decodable { let current: String; let latest: String }
        let payload = try JSONDecoder().decode([String: Item].self, from: data)
        return payload.filter { safePackage($0.key, npm: true) && $0.value.current != $0.value.latest }.map { name, item in
            .init(name: name, package: name, installed: item.current, available: item.latest, source: .npm, executable: executable, isCask: false, storeURL: nil, registryURL: registryURL)
        }
    }

    public static func safePackage(_ name: String, npm: Bool) -> Bool {
        name.range(of: npm ? "^(@[a-z0-9._-]+/)?[a-z0-9][a-z0-9._-]*$" : "^[a-zA-Z0-9][a-zA-Z0-9+_.@/-]*$", options: .regularExpression) != nil && !name.contains("..")
    }

    static var currentMacOSVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    struct StoreCatalogResult {
        let notice: AvailableUpdate?
        let detail: String
    }

    static func storeLookupURL(bundleIdentifier: String, country: String) -> URL? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleIdentifier),
            URLQueryItem(name: "entity", value: "macSoftware"),
            URLQueryItem(name: "country", value: country)
        ]
        return components?.url
    }

    private static func checkStore(_ app: InstalledApplication) async throws -> StoreCatalogResult {
        guard let identifier = app.bundleIdentifier, !identifier.isEmpty, app.isAppStore else { throw CommandError.failed }
        let country = Locale.current.region?.identifier ?? "US"
        guard let url = storeLookupURL(bundleIdentifier: identifier, country: country) else { throw CommandError.failed }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 2_000_000 else { throw CommandError.failed }
        return try parseStoreCatalog(data, app: app, macOSVersion: currentMacOSVersion, country: country)
    }

    /// Matching names, iOS listings, unknown versions, and unsupported macOS releases must not become update offers.
    static func parseStoreCatalog(_ data: Data, app: InstalledApplication, macOSVersion: String, country: String) throws -> StoreCatalogResult {
        struct Item: Decodable {
            let bundleId: String?
            let kind: String?
            let version: String?
            let trackId: Int?
            let minimumOsVersion: String?
        }
        struct Payload: Decodable { let results: [Item] }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard let identifier = app.bundleIdentifier, app.isAppStore,
              let item = payload.results.first(where: { $0.bundleId == identifier && $0.kind == "mac-software" }),
              let version = item.version, !version.isEmpty, let id = item.trackId, id > 0,
              let minimum = item.minimumOsVersion, isNumericVersion(minimum), isNumericVersion(macOSVersion)
        else { throw CommandError.failed }
        let region = "Public catalog region: \(country), based on this Mac’s locale; your App Store account may use a different region."
        guard isNumericVersion(version), isNumericVersion(app.version) else {
            return .init(notice: nil, detail: "The catalog or installed version (\(app.version) vs \(version)) isn’t a dotted number, so Viper did not compare them. Check the App Store directly. " + region)
        }
        guard isNewer(version, than: app.version) else {
            return .init(notice: nil, detail: "No newer version found in this public catalog. Account update availability is not checked. " + region)
        }
        guard !isNewer(minimum, than: macOSVersion) else {
            return .init(notice: nil, detail: "Catalog version \(version) requires macOS \(minimum); this Mac runs \(macOSVersion). Check the App Store for compatible releases. " + region)
        }
        let notice = AvailableUpdate(name: app.name, package: identifier, installed: app.version, available: version,
            source: .appStore, executable: nil, isCask: false,
            storeURL: URL(string: "macappstore://itunes.apple.com/app/id\(id)"))
        return .init(notice: notice, detail: "A newer public catalog version exists, but availability for your account and Mac is unverified. " + region)
    }

    static func isNumericVersion(_ value: String) -> Bool {
        value.range(of: "^[0-9]+(\\.[0-9]+)*$", options: .regularExpression) != nil
    }

    public static func isNewer(_ candidate: String, than installed: String) -> Bool {
        guard isNumericVersion(candidate), isNumericVersion(installed) else { return false }
        // Compare decimal strings without overflowing Int on long version components.
        let left = candidate.split(separator: ".").map { String($0.drop(while: { $0 == "0" })) }
        let right = installed.split(separator: ".").map { String($0.drop(while: { $0 == "0" })) }
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : ""
            let b = index < right.count ? right[index] : ""
            if a.count != b.count { return a.count > b.count }
            if a != b { return a > b }
        }
        return false
    }
}
