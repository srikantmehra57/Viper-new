import Foundation
import ViperCore

extension AppModel {
    /// Quarantines an unreadable privacy journal at launch so it cannot be silently overwritten.
    func preserveUnreadablePrivacyJournal() {
        guard let aside = JournalStore.quarantineIfUnreadable(AppPaths.privacyJournal, as: [PrivacyJournalEntry].self) else { return }
        settings.preservedJournals.insert(aside.path)
        notice = "A journal couldn’t be read and was saved aside. Open Settings and mark it reviewed before Viper changes anything."
    }

    func resetPermissions(for app: InstalledApplication) {
        guard settings.allowReviewedChanges else {
            notice = "Viper is only looking right now (read-only). Turn on “Allow cleaning and updates” in Settings before resetting permissions."
            return
        }
        guard !refuseUntilJournalReviewed() else { return }
        if let blocker = operations.blocker(for: .permissionReset) {
            notice = "Wait for \(blocker.activityName) to finish first."
            return
        }
        guard !isRunning(.app(app)) else {
            notice = "\(app.name) is open. Quit it before resetting permissions, so macOS can ask again cleanly."
            return
        }
        guard let identifier = app.bundleIdentifier else {
            notice = "\(app.name) has no bundle identifier, so its permissions can’t be reset."
            return
        }
        guard startOperation(.permissionReset) else { return }
        let reset = AppEnvironment.current.resetPermissions
        permissionResetTask = Task {
            defer {
                permissionResetTask = nil
                endOperation(.permissionReset)
            }
            guard !Task.isCancelled, reviewedChangesAreAllowed() else {
                notice = "The permission reset was cancelled before it started. Nothing was changed."
                return
            }
            guard !isRunning(.app(app)) else {
                notice = "\(app.name) opened before the reset started. Quit it and review the reset again."
                return
            }
            let result = await reset(identifier)
            let entry: PrivacyJournalEntry
            switch result {
            case .success:
                notice = "\(app.name)’s privacy permissions were reset. macOS will ask again the next time it needs access."
                entry = PrivacyJournalEntry(appName: app.name, bundleIdentifier: identifier, outcome: "Reset", detail: "Privacy permissions cleared; macOS will ask again.")
            case .failure:
                notice = "macOS didn’t reset \(app.name)’s permissions. You can remove its access in System Settings › Privacy & Security."
                entry = PrivacyJournalEntry(appName: app.name, bundleIdentifier: identifier, outcome: "Failed", detail: "macOS didn’t reset permissions.")
            }
            do {
                try PrivacyJournal.append(entry, to: AppPaths.privacyJournal)
            } catch let error as JournalStore.Unreadable {
                settings.preservedJournals.insert(error.preservedAt.path)
                notice = error.localizedDescription
            } catch {
                notice = "The permission reset completed, but Viper couldn’t update its activity history."
            }
            activityRevision += 1
        }
    }
}
