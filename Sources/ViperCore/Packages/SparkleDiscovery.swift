import Foundation

/// A newer version advertised by an app’s own Sparkle feed. Viper does not download or install it.
public struct AppUpdaterNotice: Identifiable, Equatable, Sendable {
    public enum Compatibility: String, Equatable, Sendable {
        case compatible
        case requirementNotStated
    }

    public var id: String { bundleIdentifier + ":" + available }
    public let name: String
    public let bundleIdentifier: String
    public let installed: String
    public let available: String
    public let feedURL: URL
    public let appURL: URL
    /// Where the feed address was read. This is the provenance of the notice.
    public let infoPlistPath: String
    /// True when the app’s Info.plist records a Sparkle public key. Viper does not use it to install anything.
    public let publicKeyRecorded: Bool
    public let minimumSystemVersion: String?
    public let compatibility: Compatibility
}

/// Reads Sparkle feed addresses from app bundles and compares appcast versions. Enclosure files are never downloaded.
public enum SparkleDiscovery {
    public struct Feed: Equatable, Sendable {
        public let url: URL
        public let publicKeyRecorded: Bool
    }

    public struct AppcastItem: Equatable, Sendable {
        public let version: String
        public let minimumSystemVersion: String?
    }

    public static let checkLimit = 40

    /// HTTPS feed addresses only. File, HTTP, and credentialed URLs are rejected.
    public static func feed(from info: [String: Any]) -> Feed? {
        let raw = (info["SUFeedURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: raw), url.scheme?.lowercased() == "https", url.user == nil,
              let host = url.host, !host.isEmpty, !host.contains(" ") else { return nil }
        let key = (info["SUPublicEDKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Feed(url: url, publicKeyRecorded: !key.isEmpty)
    }

    public static func readFeed(at app: URL) -> Feed? {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else { return nil }
        return feed(from: info)
    }

    public static func appcastItems(_ data: Data) -> [AppcastItem] {
        let parser = AppcastParser()
        let xml = XMLParser(data: data)
        xml.shouldProcessNamespaces = false
        xml.delegate = parser
        guard xml.parse() else { return [] }
        return parser.items
    }

    /// Chooses the newest numeric version that this Mac is not known to be too old to run. Non-numeric versions are not treated as updates.
    public static func assess(app: InstalledApplication, feed: Feed, items: [AppcastItem], macOS: String) -> (notice: AppUpdaterNotice?, detail: String, succeeded: Bool) {
        let provenance = "The feed address was read from \(app.url.appendingPathComponent("Contents/Info.plist").path). " +
            (feed.publicKeyRecorded ? "The app records a Sparkle public key. " : "The app does not record a Sparkle public key. ") +
            "Viper does not download or install the update."
        guard !items.isEmpty else {
            return (nil, "The feed did not list a version. \(app.name)’s update status is unknown. " + provenance, false)
        }
        let numeric = items.filter { UpdateChecker.isNumericVersion($0.version) }
        guard !numeric.isEmpty else {
            return (nil, "The feed’s versions are not dotted numbers, so Viper did not compare them. Open the app to use its updater. " + provenance, true)
        }
        let newer = numeric.filter { UpdateChecker.isNewer($0.version, than: app.version) }
        guard !newer.isEmpty else {
            return (nil, "No newer numeric version in the feed. " + provenance, true)
        }
        let candidates = newer.compactMap { item -> (AppcastItem, AppUpdaterNotice.Compatibility)? in
            guard let compatibility = compatibility(item.minimumSystemVersion, macOS: macOS) else { return nil }
            return (item, compatibility)
        }
        guard let best = candidates.max(by: { UpdateChecker.isNewer($1.0.version, than: $0.0.version) }) else {
            let required = newer.compactMap(\.minimumSystemVersion).sorted().last ?? "a newer release"
            return (nil, "The newer feed version requires macOS \(required). This Mac runs \(macOS). " + provenance, true)
        }
        guard let identifier = app.bundleIdentifier else {
            return (nil, "The app has no bundle identifier, so the feed was not offered as an update. " + provenance, false)
        }
        let notice = AppUpdaterNotice(name: app.name, bundleIdentifier: identifier, installed: app.version, available: best.0.version,
                                     feedURL: feed.url, appURL: app.url, infoPlistPath: app.url.appendingPathComponent("Contents/Info.plist").path,
                                     publicKeyRecorded: feed.publicKeyRecorded, minimumSystemVersion: best.0.minimumSystemVersion, compatibility: best.1)
        let requirement = best.1 == .compatible ? "It fits this Mac’s version." : "The feed does not state a macOS requirement."
        return (notice, "Version \(best.0.version) is newer than \(app.version). \(requirement) " + provenance, true)
    }

    private static func compatibility(_ minimum: String?, macOS: String) -> AppUpdaterNotice.Compatibility? {
        guard let minimum, !minimum.isEmpty else { return .requirementNotStated }
        guard UpdateChecker.isNumericVersion(minimum), UpdateChecker.isNumericVersion(macOS) else { return nil }
        return UpdateChecker.isNewer(minimum, than: macOS) ? nil : .compatible
    }
}

private final class AppcastParser: NSObject, XMLParserDelegate {
    var items: [SparkleDiscovery.AppcastItem] = []
    private var version: String?
    private var minimum: String?
    private var text = ""
    private var name = ""
    private var inItem = false

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {
        name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        text = ""
        if name == "item" {
            inItem = true
            version = nil
            minimum = nil
        }
        guard inItem, name == "enclosure" else { return }
        if version == nil {
            version = attributes["shortVersionString"] ?? attributes["sparkle:shortVersionString"] ?? attributes["version"] ?? attributes["sparkle:version"]
        }
        if minimum == nil {
            minimum = attributes["minimumSystemVersion"] ?? attributes["sparkle:minimumSystemVersion"]
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let ended = elementName.split(separator: ":").last.map(String.init) ?? elementName
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if inItem {
            if ended == "shortVersionString", !value.isEmpty { version = value }
            else if ended == "version", version == nil, !value.isEmpty { version = value }
            else if ended == "minimumSystemVersion", !value.isEmpty { minimum = value }
            else if ended == "item", let version {
                items.append(.init(version: version, minimumSystemVersion: minimum))
                inItem = false
            }
        }
        text = ""
    }
}
