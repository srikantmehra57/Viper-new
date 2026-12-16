import XCTest
@testable import ViperCore

final class UpdateCheckerTests: XCTestCase {
    private func app(version: String = "26.38.74") -> InstalledApplication {
        .init(name: "WhatsApp", bundleIdentifier: "net.whatsapp.WhatsApp", version: version,
              url: URL(fileURLWithPath: "/Applications/WhatsApp.app"), isSystem: false, isAppStore: true)
    }

    private func catalog(version: String = "26.39.75", minimum: String? = "12.1",
                         bundle: String = "net.whatsapp.WhatsApp", kind: String = "mac-software", id: Int = 310633997) throws -> Data {
        var item: [String: Any] = ["bundleId": bundle, "kind": kind, "version": version, "trackId": id]
        if let minimum { item["minimumOsVersion"] = minimum }
        return try JSONSerialization.data(withJSONObject: ["results": [item]])
    }

    func testNewerWhatsAppCatalogVersionRemainsUnverified() throws {
        let result = try UpdateChecker.parseStoreCatalog(catalog(), app: app(), macOSVersion: "15.6", country: "IN")
        let notice = try XCTUnwrap(result.notice)
        XCTAssertEqual(notice.installed, "26.38.74")
        XCTAssertEqual(notice.available, "26.39.75")
        XCTAssertTrue(result.detail.contains("unverified"))
        XCTAssertTrue(result.detail.contains("IN"))
        XCTAssertTrue(result.detail.contains("different region"))
        XCTAssertNil(PackageUpgrade(notice))
        XCTAssertNotNil(ExternalLink.webOrAppStore(try XCTUnwrap(notice.storeURL).absoluteString))
    }

    func testUnsupportedMacOSReleaseIsNotOffered() throws {
        let result = try UpdateChecker.parseStoreCatalog(catalog(minimum: "26.0"), app: app(), macOSVersion: "15.6", country: "US")
        XCTAssertNil(result.notice)
        XCTAssertTrue(result.detail.contains("requires macOS 26.0"))
    }

    func testCatalogRequiresExactMacIdentityAndUsableMetadata() throws {
        let invalid = try [
            catalog(bundle: "com.someone.WhatsApp"), catalog(kind: "software"),
            catalog(minimum: nil), catalog(minimum: "unknown"), catalog(id: 0)
        ]
        for data in invalid {
            XCTAssertThrowsError(try UpdateChecker.parseStoreCatalog(data, app: app(), macOSVersion: "15.6", country: "US"))
        }
        XCTAssertThrowsError(try UpdateChecker.parseStoreCatalog(Data(#"{"results":[]}"#.utf8), app: app(), macOSVersion: "15.6", country: "US"))
    }

    func testNonNumericAppStoreVersionsDoNotFailSourceOrOfferUpdates() throws {
        let nonNumericCatalog = try UpdateChecker.parseStoreCatalog(catalog(version: "latest"), app: app(), macOSVersion: "15.6", country: "US")
        XCTAssertNil(nonNumericCatalog.notice)
        XCTAssertTrue(nonNumericCatalog.detail.contains("did not compare"))

        let betaCatalog = try UpdateChecker.parseStoreCatalog(catalog(version: "26.39b1"), app: app(), macOSVersion: "15.6", country: "US")
        XCTAssertNil(betaCatalog.notice)

        let unknownInstalled = try UpdateChecker.parseStoreCatalog(catalog(), app: app(version: "Unknown"), macOSVersion: "15.6", country: "US")
        XCTAssertNil(unknownInstalled.notice)
        XCTAssertTrue(unknownInstalled.detail.contains("did not compare"))

        let lookupURL = try XCTUnwrap(UpdateChecker.storeLookupURL(bundleIdentifier: "net.whatsapp.WhatsApp", country: "US"))
        XCTAssertEqual(lookupURL.host, "itunes.apple.com")
        XCTAssertEqual(lookupURL.path, "/lookup")
        let items = URLComponents(url: lookupURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "bundleId" })?.value, "net.whatsapp.WhatsApp")
        XCTAssertEqual(items.first(where: { $0.name == "entity" })?.value, "macSoftware")
        XCTAssertEqual(items.first(where: { $0.name == "country" })?.value, "US")
    }

    func testSameAndOlderCatalogVersionsAreNotNotices() throws {
        for version in ["26.38.74", "26.38.74.0", "26.38.73"] {
            let result = try UpdateChecker.parseStoreCatalog(catalog(version: version), app: app(), macOSVersion: "15.6", country: "US")
            XCTAssertNil(result.notice)
            XCTAssertTrue(result.detail.contains("Account update availability is not checked"))
        }
    }

    func testNumericComparisonHandlesPaddingAndLargeComponents() {
        XCTAssertFalse(UpdateChecker.isNewer("01.002.0", than: "1.2"))
        XCTAssertTrue(UpdateChecker.isNewer("1.999999999999999999999999", than: "1.9"))
        XCTAssertFalse(UpdateChecker.isNewer("2.beta", than: "1.0"))
        XCTAssertFalse(UpdateChecker.isNewer("2.0", than: "Unknown"))
    }

    // MARK: Streaming check lanes

    private actor EventLog {
        struct Entry: Equatable {
            enum Kind: Equatable { case progress, result, finished }
            let kind: Kind
            let source: UpdateSource?
            let target: UpdateCheckTarget?
            let succeeded: Bool
            let detail: String
        }
        private(set) var entries: [Entry] = []
        func record(_ event: UpdateCheckEvent) {
            switch event {
            case .progress(let source, let message):
                entries.append(.init(kind: .progress, source: source, target: nil, succeeded: false, detail: message))
            case .result(let batch):
                entries.append(.init(kind: .result, source: batch.check.target?.source, target: batch.check.target, succeeded: batch.check.succeeded, detail: batch.check.detail))
            case .sourceFinished(let source):
                entries.append(.init(kind: .finished, source: source, target: nil, succeeded: false, detail: ""))
            }
        }
    }

    private func update(_ name: String, source: UpdateSource, executable: URL) -> AvailableUpdate {
        .init(name: name, package: name, installed: "1.0", available: "2.0", source: source, executable: executable, isCask: false, storeURL: nil)
    }

    private func storeTargets(_ count: Int) -> [UpdateCheckTarget] {
        (1...count).map { .init(source: .appStore, identifier: "/Applications/App\($0).app", name: "App\($0) · App Store") }
    }

    func testFastLaneStreamsResultsBeforeSlowLaneFinishes() async throws {
        let brew = URL(fileURLWithPath: "/opt/homebrew/bin/brew")
        let brewTarget = UpdateCheckTarget(source: .homebrew, identifier: brew.path, name: "Homebrew · /opt/homebrew/bin")
        let lanes = [
            UpdateChecker.UpdateCheckLane(source: .homebrew, targets: [brewTarget]),
            UpdateChecker.UpdateCheckLane(source: .appStore, targets: storeTargets(2))
        ]
        let found = update("wget", source: .homebrew, executable: brew)
        let log = EventLog()
        try await UpdateChecker.run(lanes, events: { await log.record($0) }) { target, _ in
            if target.source == .appStore { try await Task.sleep(nanoseconds: 300_000_000) }
            return .init(check: .init(target: target, detail: "Done.", succeeded: true),
                         updates: target.source == .homebrew ? [found] : [])
        }
        let entries = await log.entries
        let firstStoreResult = try XCTUnwrap(entries.firstIndex { $0.kind == .result && $0.source == .appStore })
        XCTAssertTrue(entries[..<firstStoreResult].contains { $0.kind == .result && $0.source == .homebrew })
        XCTAssertTrue(entries[..<firstStoreResult].contains { $0.kind == .finished && $0.source == .homebrew })
    }

    func testCancellationMarksRemainingTargetsUnknownAndSkipsFinished() async throws {
        let targets = storeTargets(3)
        let first = targets[0].identifier
        let log = EventLog()
        let task = Task {
            try await UpdateChecker.run([.init(source: .appStore, targets: targets)], events: { await log.record($0) }) { target, _ in
                if target.identifier == first {
                    return UpdateCheckBatch(check: .init(target: target, detail: "Done.", succeeded: true))
                }
                try await Task.sleep(nanoseconds: 120_000_000_000)
                return UpdateCheckBatch(check: .init(target: target, detail: "Done.", succeeded: true))
            }
        }
        for _ in 0..<1000 {
            if await log.entries.contains(where: { $0.kind == .result }) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected the check to throw CancellationError")
        } catch is CancellationError {}
        let entries = await log.entries
        let results = entries.filter { $0.kind == .result }
        XCTAssertEqual(results.count, 3)
        XCTAssertEqual(results.filter(\.succeeded).count, 1)
        XCTAssertEqual(results.filter { !$0.succeeded && $0.detail.contains("cancelled") }.count, 2)
        XCTAssertFalse(entries.contains { $0.kind == .finished && $0.source == .appStore })
    }

    func testFailedTargetBecomesFailedResultAndLaneContinues() async throws {
        let targets = [
            UpdateCheckTarget(source: .npm, identifier: "/a/bin/npm", name: "npm · /a/bin"),
            UpdateCheckTarget(source: .npm, identifier: "/b/bin/npm", name: "npm · /b/bin")
        ]
        let failing = targets[0].identifier
        let log = EventLog()
        try await UpdateChecker.run([.init(source: .npm, targets: targets)], events: { await log.record($0) }) { target, _ in
            if target.identifier == failing { throw CommandError.failed }
            return .init(check: .init(target: target, detail: "Done.", succeeded: true))
        }
        let entries = await log.entries
        XCTAssertEqual(entries.map(\.kind), [.result, .result, .finished])
        XCTAssertFalse(entries[0].succeeded)
        XCTAssertEqual(entries[0].detail, CommandError.failed.localizedDescription)
        XCTAssertEqual(entries[0].target, targets[0])
        XCTAssertTrue(entries[1].succeeded)
        XCTAssertEqual(entries[2].source, .npm)
    }

    func testPresetResultsEmitThenSourceFinished() async throws {
        let preset = UpdateCheckBatch(check: .init(target: .init(source: .homebrew, identifier: nil, name: "Homebrew"),
                                                 detail: "Not installed in a supported location.", succeeded: false))
        let log = EventLog()
        try await UpdateChecker.run([.init(source: .homebrew, preset: [preset])], events: { await log.record($0) }) { target, _ in
            XCTFail("No targets should be checked")
            return .init(check: .init(target: target, detail: "", succeeded: false))
        }
        let entries = await log.entries
        XCTAssertEqual(entries.map(\.kind), [.result, .finished])
        XCTAssertEqual(entries[0].target, preset.check.target)
        XCTAssertFalse(entries[0].succeeded)
    }

    // MARK: Planning

    func testPlanCoversEnabledSourcesAndPacesTheAppStore() {
        let lanes = UpdateChecker.plan(homebrew: [], npm: nil, appStoreApps: [], retrying: nil)
        XCTAssertEqual(lanes.map(\.source), [.homebrew, .appStore])
        XCTAssertTrue(lanes[0].targets.isEmpty)
        XCTAssertEqual(lanes[0].preset.count, 1)
        XCTAssertFalse(lanes[0].preset[0].check.succeeded)
        XCTAssertEqual(lanes[0].preset[0].check.detail, "Not installed in a supported location.")
        XCTAssertEqual(lanes[0].preset[0].check.target, .init(source: .homebrew, identifier: nil, name: "ignored"))
        XCTAssertEqual(lanes[1].spacing, 3_100_000_000)
        XCTAssertEqual(lanes[1].preset.first?.check.succeeded, true)
    }

    func testPlanRetriesOnlyRequestedTargets() {
        let brew = URL(fileURLWithPath: "/opt/homebrew/bin/brew")
        let npms = [URL(fileURLWithPath: "/a/bin/npm"), URL(fileURLWithPath: "/b/bin/npm")]
        // A retried npm target leaves Homebrew out entirely.
        var lanes = UpdateChecker.plan(homebrew: [brew], npm: npms, appStoreApps: nil,
                                       retrying: [.init(source: .npm, identifier: npms[0].path, name: "stale name")])
        XCTAssertEqual(lanes.map(\.source), [.npm])
        XCTAssertEqual(lanes[0].targets, [.init(source: .npm, identifier: npms[0].path, name: "npm · /a/bin")])
        XCTAssertTrue(lanes[0].preset.isEmpty)
        // A retried executable that no longer exists becomes a "No longer found" preset failure.
        lanes = UpdateChecker.plan(homebrew: [brew], npm: nil, appStoreApps: nil,
                                   retrying: [.init(source: .homebrew, identifier: "/gone/bin/brew", name: "Homebrew · /gone/bin")])
        XCTAssertEqual(lanes.map(\.source), [.homebrew])
        XCTAssertTrue(lanes[0].targets.isEmpty)
        XCTAssertEqual(lanes[0].preset.count, 1)
        XCTAssertEqual(lanes[0].preset[0].check.target?.identifier, "/gone/bin/brew")
        XCTAssertFalse(lanes[0].preset[0].check.succeeded)
        XCTAssertTrue(lanes[0].preset[0].check.detail.contains("No longer found"))
        // A retried discovery target plans the whole source again.
        lanes = UpdateChecker.plan(homebrew: [brew], npm: nil, appStoreApps: nil,
                                   retrying: [.init(source: .homebrew, identifier: nil, name: "Homebrew")])
        XCTAssertEqual(lanes[0].targets.map(\.identifier), [brew.path])
        XCTAssertTrue(lanes[0].preset.isEmpty)
    }

    // MARK: Report merging

    func testMergeReplacesTargetsAndKeepsUpdatesSorted() {
        let brewTarget = UpdateCheckTarget(source: .homebrew, identifier: "/opt/homebrew/bin/brew", name: "Homebrew · /opt/homebrew/bin")
        let npmTarget = UpdateCheckTarget(source: .npm, identifier: "/a/bin/npm", name: "npm · /a/bin")
        var report = UpdateReport()
        report.merge(.init(check: .init(target: brewTarget, detail: "ok", succeeded: true),
                           updates: [update("zed", source: .homebrew, executable: URL(fileURLWithPath: brewTarget.identifier!))]))
        report.merge(.init(check: .init(target: npmTarget, detail: "boom", succeeded: false)))
        XCTAssertEqual(report.failedTargets, [npmTarget])
        report.merge(.init(check: .init(target: npmTarget, detail: "ok", succeeded: true),
                           updates: [update("alpha", source: .npm, executable: URL(fileURLWithPath: npmTarget.identifier!))]))
        XCTAssertEqual(report.sources.count, 2)
        XCTAssertTrue(report.sources.allSatisfy(\.succeeded))
        XCTAssertTrue(report.failedTargets.isEmpty)
        XCTAssertEqual(report.updates.map(\.name), ["alpha", "zed"])
        // Merging the same outcome again replaces instead of duplicating.
        report.merge(.init(check: .init(target: npmTarget, detail: "ok", succeeded: true),
                           updates: [update("alpha", source: .npm, executable: URL(fileURLWithPath: npmTarget.identifier!))]))
        XCTAssertEqual(report.updates.map(\.name), ["alpha", "zed"])
        XCTAssertEqual(report.sources.count, 2)
    }

    // MARK: A finished target's batch is authoritative for itself

    private func storeNotice(_ package: String, name: String) -> AvailableUpdate {
        .init(name: name, package: package, installed: "1.0", available: "2.0", source: .appStore, executable: nil, isCask: false, storeURL: URL(string: "macappstore://x"))
    }

    private func updaterNotice(_ app: String, version: String = "2.0") -> AppUpdaterNotice {
        .init(name: app, bundleIdentifier: "com.example.\(app)", installed: "1.0", available: version,
              feedURL: URL(string: "https://example.com/\(app)/appcast.xml")!, appURL: URL(fileURLWithPath: "/Applications/\(app).app"),
              infoPlistPath: "/Applications/\(app).app/Contents/Info.plist", publicKeyRecorded: true,
              minimumSystemVersion: nil, compatibility: .compatible)
    }

    func testEmptySuccessRemovesOnlyThatExecutablesOffers() {
        let brewA = UpdateCheckTarget(source: .homebrew, identifier: "/opt/homebrew/bin/brew", name: "Homebrew · A")
        let brewB = UpdateCheckTarget(source: .homebrew, identifier: "/usr/local/bin/brew", name: "Homebrew · B")
        let npm = UpdateCheckTarget(source: .npm, identifier: "/a/bin/npm", name: "npm · /a/bin")
        var report = UpdateReport()
        report.merge(.init(check: .init(target: brewA, detail: "1 update", succeeded: true),
                           updates: [update("stale", source: .homebrew, executable: URL(fileURLWithPath: brewA.identifier!))]))
        report.merge(.init(check: .init(target: brewB, detail: "1 update", succeeded: true),
                           updates: [update("kept", source: .homebrew, executable: URL(fileURLWithPath: brewB.identifier!))]))
        report.merge(.init(check: .init(target: npm, detail: "1 update", succeeded: true),
                           updates: [update("npmone", source: .npm, executable: URL(fileURLWithPath: npm.identifier!))]))
        report.merge(.init(check: .init(target: brewA, detail: "No update.", succeeded: true)))
        XCTAssertEqual(report.updates.map(\.name), ["kept", "npmone"])
    }

    func testSmallerResultReplacesTheTargetsWholeSet() {
        let target = UpdateCheckTarget(source: .homebrew, identifier: "/opt/homebrew/bin/brew", name: "Homebrew")
        var report = UpdateReport()
        let brew = URL(fileURLWithPath: target.identifier!)
        report.merge(.init(check: .init(target: target, detail: "2 updates", succeeded: true),
                           updates: [update("alpha", source: .homebrew, executable: brew), update("beta", source: .homebrew, executable: brew)]))
        var newer = update("gamma", source: .homebrew, executable: brew)
        newer = .init(name: newer.name, package: newer.package, installed: newer.installed, available: "3.0",
                      source: newer.source, executable: newer.executable, isCask: newer.isCask, storeURL: newer.storeURL)
        report.merge(.init(check: .init(target: target, detail: "1 update", succeeded: true), updates: [newer]))
        XCTAssertEqual(report.updates.map(\.name), ["gamma"])
        XCTAssertEqual(report.updates.first?.available, "3.0")
        report.merge(.init(check: .init(target: target, detail: "1 update", succeeded: true), updates: [newer]))
        XCTAssertEqual(report.updates.count, 1)
    }

    func testFailedBatchClearsTheTargetsOffersAndStaysRetryable() {
        let brew = UpdateCheckTarget(source: .homebrew, identifier: "/opt/homebrew/bin/brew", name: "Homebrew")
        let npm = UpdateCheckTarget(source: .npm, identifier: "/a/bin/npm", name: "npm")
        var report = UpdateReport()
        report.merge(.init(check: .init(target: brew, detail: "1 update", succeeded: true),
                           updates: [update("stale", source: .homebrew, executable: URL(fileURLWithPath: brew.identifier!))]))
        report.merge(.init(check: .init(target: npm, detail: "1 update", succeeded: true),
                           updates: [update("npmone", source: .npm, executable: URL(fileURLWithPath: npm.identifier!))]))
        report.merge(.init(check: .init(target: brew, detail: "error", succeeded: false)))
        XCTAssertEqual(report.failedTargets, [brew])
        XCTAssertEqual(report.updates.map(\.name), ["npmone"])
    }

    func testEmptyAppStoreBatchClearsOnlyItsNotice() {
        let appA = UpdateCheckTarget(source: .appStore, identifier: "/Applications/A.app", name: "A · App Store")
        let appB = UpdateCheckTarget(source: .appStore, identifier: "/Applications/B.app", name: "B · App Store")
        let brew = UpdateCheckTarget(source: .homebrew, identifier: "/opt/homebrew/bin/brew", name: "Homebrew")
        var report = UpdateReport()
        report.merge(.init(check: .init(target: appA, detail: "notice", succeeded: true), catalogNotices: [storeNotice("com.a", name: "A")]))
        report.merge(.init(check: .init(target: appB, detail: "notice", succeeded: true), catalogNotices: [storeNotice("com.b", name: "B")]))
        report.merge(.init(check: .init(target: brew, detail: "1 update", succeeded: true),
                           updates: [update("brewed", source: .homebrew, executable: URL(fileURLWithPath: brew.identifier!))]))
        report.merge(.init(check: .init(target: appA, detail: "No update.", succeeded: true)))
        XCTAssertEqual(report.catalogNotices.map(\.name), ["B"])
        XCTAssertEqual(report.updates.map(\.name), ["brewed"])
    }

    func testEmptyAppUpdaterBatchClearsOnlyItsNotice() {
        let appA = UpdateCheckTarget(source: .appUpdater, identifier: "/Applications/A.app", name: "A · App updater")
        let appB = UpdateCheckTarget(source: .appUpdater, identifier: "/Applications/B.app", name: "B · App updater")
        var report = UpdateReport()
        report.merge(.init(check: .init(target: appA, detail: "notice", succeeded: true), updaterNotices: [updaterNotice("A")]))
        report.merge(.init(check: .init(target: appB, detail: "notice", succeeded: true), updaterNotices: [updaterNotice("B")]))
        // A same-app notice at a newer advertised version is replaced by app identity, not by id.
        report.merge(.init(check: .init(target: appA, detail: "notice", succeeded: true), updaterNotices: [updaterNotice("A", version: "3.0")]))
        XCTAssertEqual(report.updaterNotices.map(\.available), ["3.0", "2.0"])
        report.merge(.init(check: .init(target: appA, detail: "No update.", succeeded: true)))
        XCTAssertEqual(report.updaterNotices.map(\.bundleIdentifier), ["com.example.B"])
    }

    func testUnstampedOffersMatchOnlyTheirOwnRuntime() {
        let brewA = UpdateCheckTarget(source: .homebrew, identifier: "/opt/homebrew/bin/brew", name: "Homebrew · A")
        let brewB = UpdateCheckTarget(source: .homebrew, identifier: "/usr/local/bin/brew", name: "Homebrew · B")
        var report = UpdateReport()
        // A report built without merge (seeded or restored state) has no stamped provenance.
        report.updates = [update("stale", source: .homebrew, executable: URL(fileURLWithPath: brewA.identifier!)),
                          update("kept", source: .homebrew, executable: URL(fileURLWithPath: brewB.identifier!))]
        // Rechecking runtime B empty clears only B's offers; A's survive on source+executable alone.
        report.merge(.init(check: .init(target: brewB, detail: "No update.", succeeded: true)))
        XCTAssertEqual(report.updates.map(\.name), ["stale"])
        report.merge(.init(check: .init(target: brewA, detail: "No update.", succeeded: true)))
        XCTAssertTrue(report.updates.isEmpty)
    }

    func testDiscoveryAndTargetlessResultsLeaveOtherResultsAlone() {
        let brew = UpdateCheckTarget(source: .homebrew, identifier: "/opt/homebrew/bin/brew", name: "Homebrew")
        var report = UpdateReport()
        report.merge(.init(check: .init(target: brew, detail: "1 update", succeeded: true),
                           updates: [update("kept", source: .homebrew, executable: URL(fileURLWithPath: brew.identifier!))]))
        report.merge(.init(check: .init(name: "Application folders", detail: "2 folders", succeeded: true)))
        report.merge(.init(check: .init(name: "Other coverage", detail: "ok", succeeded: true)))
        // A discovery-target result (nil identifier) reports on the source, not on any executable's offers.
        report.merge(.init(check: .init(target: .init(source: .homebrew, identifier: nil, name: "Homebrew"), detail: "not found", succeeded: false)))
        XCTAssertEqual(report.updates.map(\.name), ["kept"])
        XCTAssertEqual(report.sources.count, 4)
        // A targetless check is replaced by name only, so different coverage rows coexist.
        report.merge(.init(check: .init(name: "Application folders", detail: "3 folders", succeeded: true)))
        XCTAssertEqual(report.sources.count, 4)
        XCTAssertEqual(report.sources.first { $0.name == "Application folders" }?.detail, "3 folders")
        XCTAssertEqual(report.updates.map(\.name), ["kept"])
    }

    func testTargetIdentityIgnoresDisplayName() {
        XCTAssertEqual(UpdateCheckTarget(source: .homebrew, identifier: "/a", name: "x"),
                       UpdateCheckTarget(source: .homebrew, identifier: "/a", name: "y"))
        XCTAssertNotEqual(UpdateCheckTarget(source: .homebrew, identifier: "/a", name: "x"),
                          UpdateCheckTarget(source: .npm, identifier: "/a", name: "x"))
        XCTAssertNotEqual(UpdateCheckTarget(source: .homebrew, identifier: "/a", name: "x"),
                          UpdateCheckTarget(source: .homebrew, identifier: nil, name: "x"))
        let set: Set<UpdateCheckTarget> = [.init(source: .homebrew, identifier: "/a", name: "x")]
        XCTAssertTrue(set.contains(.init(source: .homebrew, identifier: "/a", name: "different")))
    }

}
