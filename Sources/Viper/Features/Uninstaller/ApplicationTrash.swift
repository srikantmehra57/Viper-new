import AppKit
import ViperCore

/// Uses the Finder-style operation so macOS can present its normal authorization UI.
enum ApplicationTrash {
    static func move(_ url: URL) async throws -> URL? {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.main.async {
                NSWorkspace.shared.recycle([url]) { locations, error in
                    if let destination = locations[url] {
                        continuation.resume(returning: destination)
                    } else {
                        // No recorded move must never be reported as a successful uninstall.
                        continuation.resume(throwing: error ?? CocoaError(.fileWriteUnknown))
                    }
                }
            }
        }
    }
}
