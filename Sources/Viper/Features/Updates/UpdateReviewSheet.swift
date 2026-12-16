import AppKit
import SwiftUI
import ViperCore

/// Confirms a batch of updates, surfacing the dependency changes Homebrew may make beyond the selection.
struct UpdateReviewSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let pending: [AvailableUpdate]
    var includesCleanup = false
    let confirm: () -> Void

    private var items: [UpdateReviewItem] {
        UpdateReview.items(for: pending, all: model.updateReport?.updates ?? [], ignored: model.settings.ignoredUpdates)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(pending.count == 1 ? "Update \(pending.first?.name ?? "")?" : "Update \(pending.count) packages?")
                .font(.sheetTitle).tracking(-0.5).foregroundStyle(Palette.ink)
            if includesCleanup {
                Text("Selected cleanup files will move to the Trash before updates begin.").font(.copy)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    let extras = UpdateReview.extraChanges(items)
                    if !extras.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Homebrew may also upgrade these outdated dependencies, even though they aren’t selected:", systemImage: "exclamationmark.triangle.fill")
                                .font(.switzer(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                            ForEach(extras) { dep in
                                HStack(spacing: 8) {
                                    Text(dep.name).font(.compactControl)
                                    HStack(spacing: 5) {
                                        Text(dep.installed)
                                        Image(systemName: "arrow.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Palette.faint)
                                        Text(dep.available).foregroundStyle(Palette.blue)
                                    }.font(.smallText).monospacedDigit().foregroundStyle(Palette.muted)
                                    if model.isIgnored(dep) { Tag(text: "Ignored", color: Palette.yellow) }
                                }
                            }
                            Text("Ignoring a version doesn’t stop Homebrew upgrading it as a dependency.")
                                .font(.smallText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading).noticeBackground(Palette.yellow)
                    }
                    ListCard { ForEach(items) { item in row(item).listRow() } }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 120, maxHeight: 440)
            InfoLine(text: "Each one is rechecked before it starts. Homebrew may also update dependencies, which can change how related tools behave. Updates can’t be rolled back.", icon: "shield")
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(ViperButtonStyle(.secondary)).keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("updateReview.cancel")
                Spacer()
                Button(includesCleanup ? "Clean and update" : pending.count == 1 ? "Update" : "Update \(pending.count)") {
                    confirm()
                    dismiss()
                }
                    .buttonStyle(ViperButtonStyle()).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("updateReview.confirm")
            }
        }
        .padding(PageMetrics.sheetPadding).frame(width: 640).background(SheetBackground()).foregroundStyle(Palette.ink).environment(\.colorScheme, .dark)
    }

    private func row(_ item: UpdateReviewItem) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(item.update.name).font(.switzer(size: 14, weight: .semibold))
                if item.upgrade.versionDelta?.hasPrefix("major") == true { Tag(text: "Major", color: Palette.peach) }
                Spacer()
                HStack(spacing: 6) {
                    Text(item.upgrade.fromVersion).foregroundStyle(Palette.muted)
                    Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.faint)
                    Text(item.upgrade.toVersion).foregroundStyle(Palette.blue)
                }.font(.switzer(size: 12, weight: .medium)).monospacedDigit()
            }
            if let delta = item.upgrade.versionDelta { Text(delta).font(.smallText).foregroundStyle(Palette.muted) }
            Text(item.upgrade.displayCommand).font(.smallText).monospacedDigit().foregroundStyle(Palette.muted)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if let registry = item.upgrade.registryURL {
                Text("Registry: \(registry.absoluteString)").font(.smallText).foregroundStyle(Palette.muted)
            }
            if !item.outdatedDependencies.isEmpty {
                Text("Outdated dependencies: " + item.outdatedDependencies.map { "\($0.name) \($0.installed) → \($0.available)" }.joined(separator: ", "))
                    .font(.smallText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !item.otherDependencies.isEmpty {
                Text("Other dependencies (installed if missing): " + item.otherDependencies.joined(separator: ", "))
                    .font(.smallText).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
