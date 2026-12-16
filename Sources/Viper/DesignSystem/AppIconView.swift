import AppKit
import SwiftUI

/// Caches application bundle icons loaded off the main thread so scrolling lists never block on LaunchServices I/O.
@MainActor
final class AppIconCache {
    static let shared = AppIconCache()
    private let cache = NSCache<NSString, NSImage>()
    private var inflight: [String: Task<NSImage?, Never>] = [:]

    init(countLimit: Int = 250) {
        cache.countLimit = countLimit
    }

    func cachedIcon(forPath path: String) -> NSImage? {
        guard !path.isEmpty else { return nil }
        return cache.object(forKey: path as NSString)
    }

    func icon(forPath path: String) async -> NSImage? {
        guard !path.isEmpty else { return nil }
        if let hit = cache.object(forKey: path as NSString) { return hit }
        if let task = inflight[path] { return await task.value }
        let task = Task.detached(priority: .utility) { () -> NSImage? in
            NSWorkspace.shared.icon(forFile: path)
        }
        inflight[path] = task
        let image = await task.value
        inflight[path] = nil
        if let image {
            cache.setObject(image, forKey: path as NSString)
        }
        return image
    }
}

/// Asynchronous application icon view backed by `AppIconCache`.
struct AppIconView: View {
    let path: String
    var size: CGFloat = 28
    var fallbackSystemImage: String = "macwindow"
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image = image ?? AppIconCache.shared.cachedIcon(forPath: path) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                RowGlyph(symbol: fallbackSystemImage, size: size)
            }
        }
        .frame(width: size, height: size)
        .task(id: path) {
            if let hit = AppIconCache.shared.cachedIcon(forPath: path) {
                image = hit
                return
            }
            let loaded = await AppIconCache.shared.icon(forPath: path)
            if !Task.isCancelled {
                image = loaded
            }
        }
        .accessibilityHidden(true)
    }
}
