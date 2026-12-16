import Foundation

/// Every file Viper keeps on disk. Journals and history live in Application Support; disposable caches in Caches.
enum AppPaths {
    static var support: URL { AppEnvironment.current.supportDirectory }
    static var caches: URL { AppEnvironment.current.cachesDirectory }

    static var removalJournal: URL { support.appendingPathComponent("removal-journal.json") }
    static var removalTransactions: URL { support.appendingPathComponent("removal-transactions.json") }
    static var installJournal: URL { support.appendingPathComponent("install-journal.json") }
    static var packageOperations: URL { support.appendingPathComponent("package-operations.json") }
    static var memoryJournal: URL { support.appendingPathComponent("memory-journal.json") }
    static var privacyJournal: URL { support.appendingPathComponent("privacy-journal.json") }
    static var appUsage: URL { support.appendingPathComponent("app-usage.json") }
    static var scanSummary: URL { support.appendingPathComponent("scan-summary.json") }
    static var previousScanSummary: URL { support.appendingPathComponent("scan-summary-previous.json") }
    static var updateSummary: URL { support.appendingPathComponent("update-summary.json") }
    static var catalogMetadata: URL { caches.appendingPathComponent("catalog-metadata.json") }
}
