import Foundation

/// An eligible result is not authorization and must never be used without execution-time identity checks.
public enum RemovalAssessment: Equatable, Sendable {
    case protected(String)
    case reviewRequired(String)
}

public enum RemovalPolicy {
    public static func assess(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> RemovalAssessment {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let homePath = home.standardizedFileURL.resolvingSymlinksInPath().path
        let lowerPath = path.lowercased()
        let lowerHome = homePath.lowercased()
        let protected = ["/system", "/bin", "/sbin", "/usr", "/private", "/library", "/volumes", "/dev"]
        if lowerPath == "/" || lowerPath == lowerHome || protected.contains(where: { lowerPath == $0 || lowerPath.hasPrefix($0 + "/") }) {
            return .protected("This location may be required by macOS, installed tools, or other apps.")
        }
        guard lowerPath.hasPrefix(lowerHome + "/") else {
            return .protected("This location is outside the supported personal-file scope.")
        }
        let sensitive = ["library", ".ssh", ".gnupg", ".aws", ".config", ".kube", ".docker", ".netrc", ".npmrc", ".zsh_history", ".trash"]
        if sensitive.contains(where: { lowerPath == lowerHome + "/" + $0 || lowerPath.hasPrefix(lowerHome + "/" + $0 + "/") }) {
            return .protected("Settings, shared app data, and credentials need an app-specific ownership review.")
        }
        let homeComponents = URL(fileURLWithPath: lowerHome).pathComponents
        let pathComponents = URL(fileURLWithPath: lowerPath).pathComponents
        if pathComponents.dropFirst(homeComponents.count).contains(where: { $0.hasSuffix(".photoslibrary") }) {
            return .protected("This is inside a Photos library. Manage items in Photos rather than removing internal library files.")
        }
        return .reviewRequired("This may be a personal file. Review its contents and keep a backup before removing it.")
    }
}
