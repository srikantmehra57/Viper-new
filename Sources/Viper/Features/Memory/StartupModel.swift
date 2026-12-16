import Foundation
import ViperCore

struct StartupPageState {
    var report: StartupReport?
    var message: String?
    var loading = false
}

extension AppModel {
    /// Reads launch agents, daemons, and macOS Login Items. It does not enable, disable, boot out, or delete them.
    func loadStartupItems() {
        guard startupTask == nil, operations.blocker(for: .startupInventory) == nil, startOperation(.startupInventory) else { return }
        startupItems.loading = true
        startupItems.message = nil
        let read = AppEnvironment.current.readStartupItems
        startupTask = Task {
            defer {
                startupTask = nil
                startupItems.loading = false
                endOperation(.startupInventory)
            }
            do {
                let report = try await read()
                try Task.checkCancellation()
                startupItems.report = report
            } catch is CancellationError {
                startupItems.message = startupItems.report == nil ? "Reading cancelled." : "Refresh cancelled. The previous list is still shown."
            } catch {
                startupItems.message = startupItems.report == nil ? "Login and background items could not be read." : "The refresh could not finish. The previous list is still shown."
            }
        }
    }

    func cancelStartupItems() { startupTask?.cancel() }

    func openLoginItemSettings() {
        openSettings(ExternalLink.loginItemsSettings)
    }
}
