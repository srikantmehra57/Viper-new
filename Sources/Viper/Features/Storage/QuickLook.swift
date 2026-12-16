import AppKit
import QuickLookUI
import SwiftUI

/// Shows one file in Quick Look. The panel reads that file only after the user asks; it does not select or change it.
final class StorageQuickLook: NSObject, QLPreviewPanelDataSource {
    static let shared = StorageQuickLook()
    private weak var host: QuickLookHostView?
    private var urls: [URL] = []

    static func present(_ url: URL) { shared.show(url) }

    func show(_ url: URL) {
        urls = [url]
        if let host {
            host.present()
            return
        }
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.currentPreviewItemIndex = 0
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    fileprivate func attach(_ host: QuickLookHostView) { self.host = host }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { urls.count }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        urls.indices.contains(index) ? urls[index] as NSURL : nil
    }
}

/// Stays in the window so Quick Look can find a data source in the responder chain.
struct QuickLookSupport: NSViewRepresentable {
    func makeNSView(context: Context) -> QuickLookHostView {
        let view = QuickLookHostView()
        StorageQuickLook.shared.attach(view)
        return view
    }

    func updateNSView(_ nsView: QuickLookHostView, context: Context) {
        StorageQuickLook.shared.attach(nsView)
    }
}

final class QuickLookHostView: NSView {
    override var acceptsFirstResponder: Bool { true }

    func present() {
        window?.makeFirstResponder(self)
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = StorageQuickLook.shared
        panel.currentPreviewItemIndex = 0
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
}
