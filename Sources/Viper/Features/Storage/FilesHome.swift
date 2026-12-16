import SwiftUI
import ViperCore

/// Files' face: how much space a folder uses and what kind of files fill it. The space map,
/// large-file cleanup, and duplicate finder are under Explore.
struct FilesHome: View {
    @EnvironmentObject private var model: AppModel
    private let section = Page.storage

    var body: some View {
        SectionPage(page: .storage) {
            Group {
                if model.scanning { FilesScanning(progress: model.scanProgress, folder: model.selectedFolder) }
                else if let scan = model.scan { results(scan) }
                else { idle }
            }
        } details: {
            StorageView()
        }
    }

    private var idle: some View {
        HeroStack(section: section, title: "Explore your storage",
                  subtitle: "Scan \(folderName) to find the files taking up space.",
                  button: AnyView(LiftButton(title: "Scan folder") { model.startScan() }
                    .accessibilityIdentifier("files.scan"))) {
            VStack(spacing: 24) {
                if let capacity = model.capacity { CapacityPill(capacity: capacity) }
                FeatureBullets(bullets: [
                    .init(icon: "square.grid.3x3.square", title: "Space map", detail: "Compare folder sizes."),
                    .init(icon: "doc.badge.clock", title: "Large & old files", detail: "Filter by size and age."),
                    .init(icon: "plus.square.on.square", title: "Duplicates", detail: "Compare exact copies."),
                ])
            }
        } links: {
            SecondaryAction(title: "Choose another folder", icon: "folder") { model.chooseFolder() }
        }
    }

    private func results(_ scan: ScanResult) -> some View {
        let categories = scan.categories.sorted { $0.value > $1.value }.filter { $0.value > 0 }.prefix(5)
        let total = max(1, categories.reduce(Int64(0)) { $0 + $1.value })
        return HeroStack(section: section, symbol: "internaldrive", title: scan.root.lastPathComponent,
                         subtitle: "\(scan.files.formatted()) files. Explore to find what’s taking up room.",
                         button: AnyView(BigActionButton(title: "Explore") { model.setDetails(.storage, expanded: true) }
                            .accessibilityIdentifier("files.explore"))) {
            VStack(spacing: 22) {
                BigFigure(value: bytes(scan.allocatedBytes), caption: "in use")
                GeometryReader { geometry in
                    HStack(spacing: 2) {
                        ForEach(Array(categories), id: \.key) { entry in
                            Rectangle().fill(Palette.category(entry.key))
                                .frame(width: max(4, geometry.size.width * CGFloat(entry.value) / CGFloat(total) - 2))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(width: 420, height: 4)
                InfoCard(width: 420) {
                    ForEach(Array(categories.enumerated()), id: \.element.key) { index, entry in
                        if index > 0 { InfoCardDivider() }
                        HStack(spacing: 10) {
                            Circle().fill(Palette.category(entry.key)).frame(width: 6, height: 6)
                            Text(entry.key.rawValue).font(.copy).foregroundStyle(Palette.muted)
                            Spacer(minLength: 12)
                            Text(bytes(entry.value)).font(.rowTitle).monospacedDigit()
                        }
                        .padding(.vertical, 10)
                    }
                }
            }
        } links: {
            SecondaryAction(title: "Scan again", icon: "arrow.clockwise") { model.startScan() }
            SecondaryAction(title: "Choose another folder", icon: "folder") { model.chooseFolder() }
        }
    }

    private var folderName: String {
        model.selectedFolder.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
            ? "your home folder" : model.selectedFolder.lastPathComponent
    }
}

/// Live count while a folder scan runs. Observes the high-frequency progress model directly.
private struct FilesScanning: View {
    @ObservedObject var progress: ScanProgressModel
    let folder: URL
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HeroStack(section: .storage, symbol: "magnifyingglass", active: true,
                  title: progress.storage.map { bytes($0.allocatedBytes) } ?? "Scanning…",
                  subtitle: progress.storage.map { "\($0.files.formatted()) files so far · \(URL(fileURLWithPath: $0.currentFolder).lastPathComponent)" }
                    ?? "Reading \(folder.lastPathComponent)…",
                  button: AnyView(BigActionButton(title: "Stop", role: .stop) { model.cancelScan() })) {
            EmptyView()
        } links: {
            EmptyView()
        }
    }
}
