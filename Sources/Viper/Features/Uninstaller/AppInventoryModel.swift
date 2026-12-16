import Foundation
import ViperCore

extension AppModel {
    /// Measures each app bundle. Related files are not included. Cancel leaves the sizes already recorded.
    func measureAppSizes() {
        guard appSizeTask == nil, let apps = inventory?.applications, !apps.isEmpty else { return }
        appSizeTask = Task {
            defer { appSizeTask = nil }
            for app in apps {
                if Task.isCancelled { break }
                let url = app.url
                let measured = Task.detached(priority: .utility) { () -> Int64? in
                    try UninstallPlanner.allocatedSize(url)
                }
                let size: AppInventoryOrder.Size
                do {
                    let bytes = try await withTaskCancellationHandler { try await measured.value } onCancel: { measured.cancel() }
                    try Task.checkCancellation()
                    size = bytes.map(AppInventoryOrder.Size.bytes) ?? .unavailable
                } catch is CancellationError {
                    break
                } catch {
                    size = .unavailable
                }
                appSizes[app.id] = size
                if appSpotlightUse[app.id] == nil, let lastUsed = SpotlightUsage.read(url).lastUsed {
                    appSpotlightUse[app.id] = lastUsed
                }
            }
        }
    }

    func cancelAppSizeMeasurement() { appSizeTask?.cancel() }

    func appFacts(_ app: InstalledApplication) -> AppInventoryOrder.Facts {
        let local = app.bundleIdentifier.map { usageHistory.usage(of: $0) } ?? AppUsage()
        return AppInventoryOrder.Facts(
            size: appSizes[app.id] ?? .notMeasured,
            vendor: AppInventoryOrder.vendor(of: app),
            source: app.sourceLabel,
            use: AppInventoryOrder.use(local: local, spotlightLastUsed: appSpotlightUse[app.id])
        )
    }
}
