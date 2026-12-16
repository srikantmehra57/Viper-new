import XCTest
@testable import ViperCore

final class OperationCoordinatorTests: XCTestCase {
    private func coordinator(_ kinds: [OperationKind]) -> OperationCoordinator {
        OperationCoordinator(active: Set(kinds))
    }

    func testUpdateCheckBlockersMatchLegacyGuards() {
        for kind: OperationKind in [.install, .update, .uninstall, .cleanup, .freeMemory, .installDetection, .catalogRefresh, .installReview] {
            XCTAssertNotNil(coordinator([kind]).blocker(for: .updateCheck), "\(kind) should block the update check")
        }
        XCTAssertNil(coordinator([.storageScan]).blocker(for: .updateCheck))
        XCTAssertNil(coordinator([.recoveryVerification]).blocker(for: .updateCheck))
        XCTAssertEqual(coordinator([.storageScan]).blocker(for: .storageScan), .storageScan)
        XCTAssertNil(coordinator([.updateCheck]).blocker(for: .storageScan))
        XCTAssertEqual(coordinator([.storageScan]).blocker(for: .duplicateScan), .storageScan)
        XCTAssertEqual(coordinator([.duplicateScan]).blocker(for: .storageScan), .duplicateScan)
        XCTAssertNil(coordinator([.duplicateScan]).blocker(for: .updateCheck))
        XCTAssertNotNil(coordinator([.duplicateScan]).blocker(for: .resetSettings))
    }

    func testUpdateJoinsItselfButNothingElse() {
        var busy = coordinator([.update])
        XCTAssertNil(busy.blocker(for: .update))
        XCTAssertTrue(busy.begin(.update))
        XCTAssertEqual(busy.active, [.update])
        XCTAssertNotNil(coordinator([.install]).blocker(for: .update))
    }

    func testInstallCannotJoinItself() {
        var busy = coordinator([.install])
        XCTAssertNotNil(busy.blocker(for: .install))
        XCTAssertFalse(busy.begin(.install))
        XCTAssertEqual(busy.active, [.install])
    }

    func testForceQuitIsAllowedDuringReadsButNotMutations() {
        XCTAssertNil(coordinator([.updateCheck]).blocker(for: .forceQuit))
        XCTAssertNil(coordinator([.installReview]).blocker(for: .forceQuit))
        XCTAssertNotNil(coordinator([.cleanup]).blocker(for: .forceQuit))
        XCTAssertNotNil(coordinator([.recoveryVerification]).blocker(for: .forceQuit))
    }

    func testRecoveryVerificationBlocksMutationsButNotReads() {
        for kind: OperationKind in [.install, .update, .uninstall, .cleanup, .freeMemory, .forceQuit] {
            XCTAssertNotNil(coordinator([.recoveryVerification]).blocker(for: kind), "verification should block \(kind)")
            XCTAssertNotNil(coordinator([kind]).blocker(for: .recoveryVerification), "\(kind) should block verification")
        }
        for kind: OperationKind in [.updateCheck, .installDetection, .catalogRefresh, .installReview, .storageScan, .duplicateScan] {
            XCTAssertNil(coordinator([.recoveryVerification]).blocker(for: kind), "verification should not block \(kind)")
            XCTAssertNil(coordinator([kind]).blocker(for: .recoveryVerification), "\(kind) should not block verification")
        }
    }

    func testCheckOnlyKinds() {
        XCTAssertNil(coordinator([.updateCheck]).blocker(for: .restore))
        for kind: OperationKind in [.install, .update, .uninstall, .cleanup, .freeMemory, .forceQuit] {
            XCTAssertNotNil(coordinator([kind]).blocker(for: .restore))
        }
        for kind: OperationKind in [.install, .update, .uninstall] {
            XCTAssertNotNil(coordinator([kind]).blocker(for: .commandLineInventory))
            XCTAssertNotNil(coordinator([.commandLineInventory]).blocker(for: kind))
        }
        XCTAssertNil(coordinator([.cleanup]).blocker(for: .commandLineInventory))
        XCTAssertNil(coordinator([.catalogRefresh]).blocker(for: .commandLineInventory))
        XCTAssertNotNil(coordinator([.storageScan]).blocker(for: .resetSettings))
        XCTAssertNotNil(coordinator([.update]).blocker(for: .resetSettings))
        XCTAssertNotNil(coordinator([.commandLineInventory]).blocker(for: .resetSettings))
        XCTAssertNil(coordinator([.recoveryVerification]).blocker(for: .resetSettings))
    }

    func testBlockerIsDeterministicInDeclarationOrder() {
        // update comes before uninstall and cleanup in allCases, so it wins.
        XCTAssertEqual(coordinator([.cleanup, .uninstall, .update]).blocker(for: .updateCheck), .update)
        XCTAssertEqual(coordinator([.installDetection, .updateCheck]).blocker(for: .installReview), .updateCheck)
    }

    func testEndOfInactiveKindIsANoOp() {
        var coordinator = coordinator([.updateCheck])
        coordinator.end(.install)
        XCTAssertEqual(coordinator.active, [.updateCheck])
        coordinator.end(.updateCheck)
        XCTAssertTrue(coordinator.active.isEmpty)
    }

    func testSystemReadBlocksItselfAndResetButCanCoexistWithMaintenance() {
        XCTAssertEqual(coordinator([.systemCheck]).blocker(for: .systemCheck), .systemCheck)
        XCTAssertEqual(coordinator([.systemCheck]).blocker(for: .resetSettings), .systemCheck)
        for kind in OperationCoordinator.mutations.union(OperationCoordinator.reads) {
            XCTAssertNil(coordinator([kind]).blocker(for: .systemCheck))
            XCTAssertNil(coordinator([.systemCheck]).blocker(for: kind))
        }
    }

    func testPermissionResetCannotOverlapOtherChangesOrAppChecks() {
        for kind in OperationCoordinator.mutations.union(OperationCoordinator.reads).union([.recoveryVerification]) {
            XCTAssertNotNil(coordinator([kind]).blocker(for: .permissionReset), "\(kind) must block a reset")
            XCTAssertNotNil(coordinator([.permissionReset]).blocker(for: kind), "A reset must block \(kind)")
        }
        XCTAssertNotNil(coordinator([.permissionReset]).blocker(for: .restore))
        XCTAssertNotNil(coordinator([.permissionReset]).blocker(for: .resetSettings))
    }

    func testUninstallReviewBlocksChangesAndResetButAllowsIndependentReads() {
        for kind in OperationCoordinator.mutations {
            XCTAssertNotNil(coordinator([kind]).blocker(for: .uninstallReview))
            if kind != .forceQuit { XCTAssertNotNil(coordinator([.uninstallReview]).blocker(for: kind)) }
        }
        XCTAssertNotNil(coordinator([.uninstallReview]).blocker(for: .resetSettings))
        XCTAssertNotNil(coordinator([.uninstallReview]).blocker(for: .uninstallReview))
        XCTAssertNil(coordinator([.updateCheck]).blocker(for: .uninstallReview))
        XCTAssertNil(coordinator([.systemCheck]).blocker(for: .uninstallReview))
    }

    func testScanAndInventoryKindsSupportMacScanConcurrencyAndBlockUnsafeOverlaps() {
        let macScanKinds: [OperationKind] = [.storageScan, .junkScan, .leftoverScan, .updateCheck, .systemCheck]
        for activeKind in macScanKinds {
            for candidate in macScanKinds where candidate != activeKind {
                XCTAssertNil(coordinator([activeKind]).blocker(for: candidate), "\(activeKind) must not block \(candidate)")
            }
            XCTAssertNotNil(coordinator([activeKind]).blocker(for: activeKind))
            XCTAssertNotNil(coordinator([activeKind]).blocker(for: .resetSettings))
        }

        for scanKind: OperationKind in [.junkScan, .leftoverScan] {
            for blocker: OperationKind in [.cleanup, .uninstall] {
                XCTAssertNotNil(coordinator([blocker]).blocker(for: scanKind))
                XCTAssertNotNil(coordinator([scanKind]).blocker(for: blocker))
            }
        }

        XCTAssertNotNil(coordinator([.appInventory]).blocker(for: .appInventory))
        XCTAssertNotNil(coordinator([.appInventory]).blocker(for: .uninstall))
        XCTAssertNotNil(coordinator([.uninstall]).blocker(for: .appInventory))
        XCTAssertNotNil(coordinator([.appInventory]).blocker(for: .resetSettings))

        var cliCoordinator = OperationCoordinator()
        XCTAssertTrue(cliCoordinator.begin(.commandLineInventory))
        XCTAssertFalse(cliCoordinator.begin(.commandLineInventory))
        XCTAssertNotNil(cliCoordinator.blocker(for: .install))
        XCTAssertNotNil(cliCoordinator.blocker(for: .update))
        XCTAssertNotNil(cliCoordinator.blocker(for: .uninstall))
        cliCoordinator.end(.commandLineInventory)
        XCTAssertTrue(cliCoordinator.active.isEmpty)

        XCTAssertNotNil(coordinator([.startupInventory]).blocker(for: .startupInventory))
        XCTAssertNotNil(coordinator([.startupInventory]).blocker(for: .resetSettings))

        for blocker: OperationKind in [.memoryScan, .freeMemory, .forceQuit] {
            XCTAssertNotNil(coordinator([blocker]).blocker(for: .memoryScan))
            XCTAssertNotNil(coordinator([.memoryScan]).blocker(for: blocker))
        }
        XCTAssertNotNil(coordinator([.memoryScan]).blocker(for: .resetSettings))
    }
}
