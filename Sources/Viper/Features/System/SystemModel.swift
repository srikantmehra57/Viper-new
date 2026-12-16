import Foundation
import ViperCore

struct SystemPageState {
    var snapshot: SystemSnapshot?
    var message: String?
    var copied = false
    var isMacScan = false
}

extension AppModel {
    var readingSystem: Bool { operations.isActive(.systemCheck) }

    /// Opening the page reuses its last reading; explicit Refresh requests a new snapshot.
    func loadSystemIfNeeded() {
        guard systemState.snapshot == nil else { return }
        refreshSystem()
    }

    func refreshSystem(macScanToken: UUID? = nil) {
        guard systemReadTask == nil, operations.blocker(for: .systemCheck) == nil, startOperation(.systemCheck) else {
            settleMacScan(.system, token: macScanToken, .failed("A system reading is already running."))
            return
        }
        systemState.message = nil
        systemState.copied = false
        systemState.isMacScan = (macScanToken != nil)
        let read = AppEnvironment.current.readSystem
        let sampled = Task.detached(priority: .utility) { try await read() }
        systemReadTask = Task {
            defer { systemReadTask = nil; systemState.isMacScan = false; endOperation(.systemCheck) }
            do {
                let snapshot = try await withTaskCancellationHandler { try await sampled.value } onCancel: { sampled.cancel() }
                try Task.checkCancellation()
                systemState.snapshot = snapshot
                settleMacScan(.system, token: macScanToken, .finished, system: MacScanConsolidator.systemSlice(snapshot))
            } catch is CancellationError {
                systemState.message = systemState.snapshot == nil ? "Reading cancelled." : "Refresh cancelled. The previous reading is still shown."
                settleMacScan(.system, token: macScanToken, .cancelled("System reading cancelled. Nothing was changed."))
            } catch {
                systemState.message = systemState.snapshot == nil ? "The system reading couldn't finish. Try Refresh again."
                    : "The refresh couldn't finish. The previous reading is still shown."
                settleMacScan(.system, token: macScanToken, .failed(systemState.message ?? "The system reading couldn't finish."))
            }
        }
    }

    func cancelSystemReading() { systemReadTask?.cancel() }

    /// Leaving the System page cancels a standalone read, without interrupting an active Scan my Mac pass.
    func cancelStandaloneSystemReading() {
        guard macScan.phases[.system] != .running, !systemState.isMacScan else { return }
        cancelSystemReading()
    }

    func copySystemReport() {
        guard let snapshot = systemState.snapshot else { return }
        AppEnvironment.current.copySystemReport(SystemHealth.report(snapshot))
        systemState.copied = true
    }
}
