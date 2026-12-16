import Foundation
import ViperCore

/// Presentation data comes from completed scans and journals, never estimates or a second disk walk.
enum OverviewContent {
    struct StorageSlice: Identifiable {
        let id: String
        let title: String
        let category: StorageCategory?
        let bytes: Int64
        let fraction: Double
    }

    static func storageSlices(_ scan: StoredScanSummary) -> [StorageSlice] {
        guard scan.allocatedBytes > 0 else { return [] }
        let categories = StorageCategory.allCases.compactMap { category -> (StorageCategory, Int64)? in
            guard let amount = scan.categories[category.rawValue], amount > 0 else { return nil }
            return (category, amount)
        }.sorted { $0.1 == $1.1 ? $0.0.rawValue < $1.0.rawValue : $0.1 > $1.1 }
        let known = categories.reduce(0.0) { $0 + Double($1.1) }
        let knownBytes = categories.reduce(Int64(0)) { total, item in
            let sum = total.addingReportingOverflow(item.1)
            return sum.overflow ? Int64.max : sum.partialValue
        }
        let remainder = max(0, scan.allocatedBytes - knownBytes)
        let denominator = max(Double(scan.allocatedBytes), known)
        var slices = categories.map {
            StorageSlice(id: $0.0.rawValue, title: $0.0.rawValue, category: $0.0,
                         bytes: $0.1, fraction: Double($0.1) / denominator)
        }
        if remainder > 0 {
            slices.append(.init(id: "unclassified", title: "Unclassified", category: nil,
                                bytes: remainder, fraction: Double(remainder) / denominator))
        }
        return slices
    }

    enum ActivityTone { case neutral, good, attention }
    struct Activity: Identifiable {
        let id: String
        let date: Date
        let title: String
        let detail: String
        let icon: String
        let outcome: String
        let tone: ActivityTone
    }

    static func activity(scan: StoredScanSummary?, check: UpdateCheckSummary?, journal: [InstallJournalEntry], limit: Int = 5) -> [Activity] {
        guard limit > 0 else { return [] }
        var result = journal.map { entry in
            Activity(id: entry.id.uuidString, date: entry.date, title: entry.appName,
                     detail: entry.source + (entry.version.map { " · " + $0 } ?? ""),
                     icon: entry.appID.hasPrefix("update:") ? "arrow.down.circle" : "shippingbox",
                     outcome: entry.outcome,
                     tone: ["Installed", "Updated", "Already installed", "Already current", "Already up to date"].contains(entry.outcome) ? .good : .attention)
        }
        if let scan {
            result.append(.init(id: "scan:" + scan.root, date: scan.completedAt, title: "Storage scan",
                detail: "\(scan.files.formatted()) files · \(URL(fileURLWithPath: scan.root).lastPathComponent)",
                icon: "chart.bar.xaxis", outcome: scan.hasLimitedCoverage ? "Partial" : "Completed",
                tone: scan.hasLimitedCoverage ? .attention : .good))
        }
        if let check {
            result.append(.init(id: "update-check", date: check.checkedAt, title: "App update check",
                detail: "\(check.confirmedUpdates) confirmed update\(check.confirmedUpdates == 1 ? "" : "s") at that check",
                icon: "arrow.triangle.2.circlepath", outcome: check.failedChecks > 0 ? "Incomplete" : "Checked",
                tone: check.failedChecks > 0 ? .attention : .neutral))
        }
        return Array(result.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }.prefix(limit))
    }
}
