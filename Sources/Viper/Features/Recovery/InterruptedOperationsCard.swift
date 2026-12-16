import AppKit
import SwiftUI
import ViperCore

/// Surfaces install/update batches a previous run never finished, with read-only verification of what completed.
/// Retrying means going through the normal review path again; nothing here runs a change.
struct InterruptedOperationsCard: View {
    @EnvironmentObject private var model: AppModel
    /// nil shows both kinds (Overview); the Updates and Discover pages each show their own kind.
    let kind: PackageOperation.Kind?

    init(kind: PackageOperation.Kind? = nil) { self.kind = kind }

    private var operations: [PackageOperation] {
        model.interruptedOperations.filter { kind == nil || $0.kind == kind }
    }

    var body: some View {
        if !operations.isEmpty {
            Card {
                HStack(spacing: 10) {
                    RowGlyph(symbol: "exclamationmark.arrow.triangle.2.circlepath", size: 34, tint: Palette.yellow)
                    Text("Interrupted \(kindLabel)").font(.cardTitle)
                }
                ForEach(operations) { operation in
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Interrupted \(operation.kind == .install ? "install" : "update") · \(operation.createdAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.compactControl)
                        ForEach(operation.unfinished) { item in itemRow(operation, item) }
                        HStack(spacing: 10) {
                            if operation.kind == .install {
                                Button("Review again") { model.reviewInterruptedInstalls(operation.id) }
                                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(model.verifyingRecovery || model.packageOperationBusy || model.updating)
                                    .help("Runs the full revalidating install review for the items that didn’t finish.")
                            } else {
                                Button("Check for updates") { model.recheckInterruptedUpdates() }
                                    .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(model.verifyingRecovery || model.packageOperationBusy)
                                    .help("Runs a fresh update check; items that still need updating can be selected and reviewed normally.")
                            }
                            Button("Verify again") { model.verifyInterruptedOperations() }
                                .buttonStyle(ViperButtonStyle(.secondary, compact: true)).disabled(model.verifyingRecovery || model.packageOperationBusy || model.updating)
                            Spacer()
                            Button("Dismiss") { model.dismissInterruptedOperation(operation.id) }.buttonStyle(ViperButtonStyle(.secondary, compact: true))
                                .help("Records each unfinished item as interrupted in the install history, then clears this notice.")
                        }
                    }
                    if operation.id != operations.last?.id { GlowDivider() }
                }
                Footnote(text: "If Homebrew or npm is still running from before, let it finish, then verify again. Nothing is retried without your review.")
            }
        }
    }

    private var kindLabel: String {
        switch kind {
        case .install: return "installs"
        case .update: return "updates"
        case nil: return "package work"
        }
    }

    private func itemRow(_ operation: PackageOperation, _ item: PackageOperation.Item) -> some View {
        let status = model.recoveryStatuses["\(operation.id.uuidString):\(item.id)"]
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name + (item.toVersion.map { " → \($0)" } ?? "")).font(.compactControl)
                Text(stateLine(item, status: status)).font(.smallText).foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 8)
            verification(status)
        }
    }

    private func stateLine(_ item: PackageOperation.Item, status: RecoveryStatus?) -> String {
        switch item.state {
        // "nothing was changed" only once verification says the item didn't happen.
        case .pending:
            if case .notCompleted = status { return "Never started — nothing was changed" }
            return "Never started"
        case .started: return "Was running when Viper stopped"
        default: return ""
        }
    }

    @ViewBuilder private func verification(_ status: RecoveryStatus?) -> some View {
        switch status {
        case .completed(let version):
            Label("Completed — now on \(version)", systemImage: "checkmark.circle.fill")
                .font(.smallLabel).foregroundStyle(Palette.mint)
        case .notCompleted(let current):
            Label("Not completed" + (current.map { " (currently \($0))" } ?? " (not installed)"), systemImage: "exclamationmark.circle.fill")
                .font(.smallLabel).foregroundStyle(Palette.yellow)
        case .unknown(let reason):
            Label("Unknown — \(reason)", systemImage: "questionmark.circle.fill")
                .font(.smallLabel).foregroundStyle(Palette.yellow).lineLimit(2)
        case nil:
            HStack(spacing: 6) {
                ScanPulse()
                Text("Verifying…").font(.smallText).foregroundStyle(Palette.muted)
            }
        }
    }
}
