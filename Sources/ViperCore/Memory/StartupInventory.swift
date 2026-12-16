import Foundation

/// A login or background item Viper can see. This inventory never enables, disables, or removes one.
public struct StartupItem: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case launchAgent = "Launch agent"
        case launchDaemon = "Launch daemon"
        case loginItem = "Login item"
    }
    public enum Origin: String, Sendable {
        case user = "Your Library"
        case local = "This Mac"
        case system = "macOS"
        case loginItems = "Login Items"
    }
    public enum Status: String, Sendable {
        case loaded = "Loaded"
        case notLoaded = "Not loaded"
        case disabled = "Disabled"
        case unknown = "Status unknown"
    }

    public var id: String { "\(kind.rawValue):\(origin.rawValue):\(label):\(location)" }
    public let label: String
    public let kind: Kind
    public let origin: Origin
    /// Plist path. This is the file macOS reads, not a running process.
    public let location: String
    /// Executable named by the plist, when one is recorded.
    public let program: String?
    /// Bundle identifier recorded on the plist. Nil means the owner was not recorded.
    public let owner: String?
    public let status: Status
    public let runAtLoad: Bool?
    /// Nil when the plist does not say. A missing value is not “does not restart”.
    public let keepAlive: Bool?
    /// System and machine-wide items stay under macOS. Viper does not change them.
    public let systemProtected: Bool
}

public struct StartupReport: Equatable, Sendable {
    public var items: [StartupItem]
    public var unavailable: [String]
    public var bounded: Bool
    /// False when user launchd’s list could not be read. Agent status then stays unknown unless the plist itself says disabled.
    public var statusKnown: Bool
    /// False when launchd’s system domain could not be read for LaunchDaemons.
    public var systemStatusKnown: Bool
    /// False when System Settings Login Items (sfltool dumpbtm) could not be read.
    public var loginItemsKnown: Bool

    public init(items: [StartupItem], unavailable: [String], bounded: Bool, statusKnown: Bool,
                systemStatusKnown: Bool = true, loginItemsKnown: Bool = true) {
        self.items = items
        self.unavailable = unavailable
        self.bounded = bounded
        self.statusKnown = statusKnown
        self.systemStatusKnown = systemStatusKnown
        self.loginItemsKnown = loginItemsKnown
    }
}

public enum StartupInventory {
    public struct Directory: Sendable {
        public var url: URL
        public var origin: StartupItem.Origin
        public var kind: StartupItem.Kind
        public var systemProtected: Bool

        public init(url: URL, origin: StartupItem.Origin, kind: StartupItem.Kind, systemProtected: Bool) {
            self.url = url
            self.origin = origin
            self.kind = kind
            self.systemProtected = systemProtected
        }
    }

    public static let itemLimit = 400

    public static func standardDirectories(home: URL) -> [Directory] {
        [
            Directory(url: home.appendingPathComponent("Library/LaunchAgents"), origin: .user, kind: .launchAgent, systemProtected: false),
            Directory(url: URL(fileURLWithPath: "/Library/LaunchAgents"), origin: .local, kind: .launchAgent, systemProtected: true),
            Directory(url: URL(fileURLWithPath: "/Library/LaunchDaemons"), origin: .local, kind: .launchDaemon, systemProtected: true)
        ]
    }

    /// Reads the standard agent/daemon folders, launchd user and system domains, and macOS Login Items.
    /// Read-only: never boots out, enables, disables, or removes anything.
    public static func load(home: URL = FileManager.default.homeDirectoryForCurrentUser) async throws -> StartupReport {
        try Task.checkCancellation()
        let launchctl = URL(fileURLWithPath: "/bin/launchctl")
        let sfltool = URL(fileURLWithPath: "/usr/bin/sfltool")
        let uid = getuid()
        async let listed = optionalCommand(launchctl, arguments: ["list"])
        async let disabled = optionalCommand(launchctl, arguments: ["print-disabled", "gui/\(uid)"])
        async let systemListed = optionalCommand(launchctl, arguments: ["print", "system"])
        async let systemDisabled = optionalCommand(launchctl, arguments: ["print-disabled", "system"])
        async let btm = optionalCommand(sfltool, arguments: ["dumpbtm"], timeout: 15)
        let (listOut, disabledOut, sysListOut, sysDisabledOut, btmOut) = await (listed, disabled, systemListed, systemDisabled, btm)
        try Task.checkCancellation()
        let listText = listOut?.status == 0 ? String(decoding: listOut?.data ?? Data(), as: UTF8.self) : nil
        let disabledText = disabledOut?.status == 0 ? String(decoding: disabledOut?.data ?? Data(), as: UTF8.self) : nil
        let systemListText = sysListOut?.status == 0 ? String(decoding: sysListOut?.data ?? Data(), as: UTF8.self) : nil
        let systemDisabledText = sysDisabledOut?.status == 0 ? String(decoding: sysDisabledOut?.data ?? Data(), as: UTF8.self) : nil
        let btmText = btmOut?.status == 0 ? String(decoding: btmOut?.data ?? Data(), as: UTF8.self) : nil
        return read(directories: standardDirectories(home: home),
                    launchctlList: listText, disabledListing: disabledText,
                    systemLaunchctlList: systemListText, systemDisabledListing: systemDisabledText,
                    btmListing: btmText, uid: uid)
    }

    private static func optionalCommand(_ executable: URL, arguments: [String], timeout: TimeInterval = 20) async -> CommandOutput? {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return try? await CommandRunner.run(executable, arguments: arguments, timeout: timeout)
    }

    public static func read(directories: [Directory], launchctlList: String?, disabledListing: String?,
                            systemLaunchctlList: String? = nil, systemDisabledListing: String? = nil,
                            btmListing: String? = nil, uid: uid_t = getuid(), limit: Int = itemLimit) -> StartupReport {
        let agentListed = launchctlList.map(listedLabels) ?? []
        let agentDisabled = disabledListing.map(disabledLabels) ?? []
        let agentStatusKnown = launchctlList != nil
        let parsedSystemListed = systemLaunchctlList.flatMap(systemListedLabels)
        let daemonListed = parsedSystemListed ?? []
        let daemonDisabled = systemDisabledListing.map(disabledLabels) ?? []
        let daemonStatusKnown = parsedSystemListed != nil
        let hasDaemons = directories.contains { $0.kind == .launchDaemon }
        var items: [StartupItem] = []
        var unavailable: [String] = []
        var seenLocations = Set<String>()
        var seenLabels = Set<String>()
        for directory in directories {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: directory.url.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            guard let names = try? FileManager.default.contentsOfDirectory(at: directory.url, includingPropertiesForKeys: nil) else {
                unavailable.append(directory.url.path)
                continue
            }
            let domainListed = directory.kind == .launchDaemon ? daemonListed : agentListed
            let domainDisabled = directory.kind == .launchDaemon ? daemonDisabled : agentDisabled
            let domainStatusKnown = directory.kind == .launchDaemon ? daemonStatusKnown : agentStatusKnown
            for url in names where url.pathExtension == "plist" {
                guard let item = item(at: url, directory: directory, listed: domainListed, disabled: domainDisabled, statusKnown: domainStatusKnown) else {
                    unavailable.append(url.path)
                    continue
                }
                seenLocations.insert(URL(fileURLWithPath: item.location).standardizedFileURL.path)
                seenLabels.insert(item.label)
                items.append(item)
            }
        }
        let parsedBTM = btmListing.flatMap { parseBTMItems($0, uid: uid, existingLocations: seenLocations, existingLabels: seenLabels) }
        if let parsedBTM {
            items.append(contentsOf: parsedBTM)
        }
        items.sort { lhs, rhs in
            if lhs.systemProtected != rhs.systemProtected { return !lhs.systemProtected }
            return lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
        }
        let bounded = items.count > limit
        if bounded { items = Array(items.prefix(limit)) }
        return StartupReport(items: items, unavailable: unavailable, bounded: bounded, statusKnown: agentStatusKnown,
                             systemStatusKnown: hasDaemons ? daemonStatusKnown : true,
                             loginItemsKnown: parsedBTM != nil)
    }

    public static func systemListedLabels(_ text: String) -> Set<String>? {
        var inServices = false
        var sawServices = false
        var labels = Set<String>()
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if !inServices {
                if trimmed == "services = {" {
                    inServices = true
                    sawServices = true
                }
                continue
            }
            if trimmed == "}" {
                inServices = false
                continue
            }
            let parts = trimmed.split(whereSeparator: \.isWhitespace)
            if parts.count >= 3, let label = parts.last, !label.isEmpty {
                labels.insert(String(label))
            }
        }
        return sawServices ? labels : nil
    }

    public static func listedLabels(_ text: String) -> Set<String> {
        var labels = Set<String>()
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard parts.count >= 3 else { continue }
            let label = String(parts[2]).trimmingCharacters(in: .whitespaces)
            guard !label.isEmpty, label != "Label" else { continue }
            labels.insert(label)
        }
        return labels
    }

    public static func disabledLabels(_ text: String) -> Set<String> {
        var labels = Set<String>()
        for line in text.split(separator: "\n") {
            guard line.contains("=> disabled") else { continue }
            guard let open = line.firstIndex(of: "\""), let close = line[line.index(after: open)...].firstIndex(of: "\"") else { continue }
            let label = String(line[line.index(after: open)..<close])
            if !label.isEmpty { labels.insert(label) }
        }
        return labels
    }

    public static func status(disabledInPlist: Bool?, label: String, listed: Set<String>, disabled: Set<String>, statusKnown: Bool) -> StartupItem.Status {
        if disabledInPlist == true || disabled.contains(label) { return .disabled }
        guard statusKnown else { return .unknown }
        return listed.contains(label) ? .loaded : .notLoaded
    }

    private static func item(at url: URL, directory: Directory, listed: Set<String>, disabled: Set<String>, statusKnown: Bool) -> StartupItem? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let label = plist["Label"] as? String,
              !label.isEmpty, label.count < 512, !label.contains("\n"), !label.contains("/") else { return nil }
        let program = programPath(plist)
        return StartupItem(label: label, kind: directory.kind, origin: directory.origin, location: url.path, program: program,
                           owner: owner(plist, program: program), status: status(disabledInPlist: plist["Disabled"] as? Bool, label: label, listed: listed, disabled: disabled, statusKnown: statusKnown),
                           runAtLoad: plist["RunAtLoad"] as? Bool, keepAlive: keepAlive(plist["KeepAlive"]), systemProtected: directory.systemProtected)
    }

    private static func owner(_ plist: [String: Any], program: String?) -> String? {
        if let one = plist["AssociatedBundleIdentifiers"] as? String, !one.isEmpty { return one }
        if let many = plist["AssociatedBundleIdentifiers"] as? [String], let first = many.first(where: { !$0.isEmpty }) { return first }
        guard let program else { return nil }
        return bundleOwner(forExecutablePath: program)
    }

    private static func bundleOwner(forExecutablePath path: String) -> String? {
        var current = URL(fileURLWithPath: path).standardizedFileURL
        while current.path.count > 1 {
            if current.pathExtension.lowercased() == "app" {
                let infoURL = current.appendingPathComponent("Contents/Info.plist")
                if let data = try? Data(contentsOf: infoURL),
                   let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                    if let id = info["CFBundleIdentifier"] as? String, !id.isEmpty { return id }
                    if let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String), !name.isEmpty { return name }
                }
                return current.deletingPathExtension().lastPathComponent
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            current = parent
        }
        return nil
    }

    private static func programPath(_ plist: [String: Any]) -> String? {
        if let program = plist["Program"] as? String, program.hasPrefix("/") { return program }
        if let arguments = plist["ProgramArguments"] as? [String], let first = arguments.first, first.hasPrefix("/") { return first }
        if let bundleProgram = plist["BundleProgram"] as? String, !bundleProgram.isEmpty { return bundleProgram }
        return nil
    }

    /// Parses user/system login and background entries from `sfltool dumpbtm`.
    /// Returns nil when the output does not contain BTM UID sections (for example, restricted or unsupported).
    public static func parseBTMItems(_ text: String, uid: uid_t = getuid(), existingLocations: Set<String> = [], existingLabels: Set<String> = []) -> [StartupItem]? {
        var sawRecords = false
        var activeUID: Int64?
        var items: [StartupItem] = []
        var current: [String: String]?
        var currentUID: Int64?

        func clean(_ value: String?) -> String? {
            guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty, raw != "(null)" else { return nil }
            return raw
        }

        func flush() {
            guard let fields = current, let recordUID = currentUID else { current = nil; return }
            current = nil
            guard let typeRaw = clean(fields["Type"])?.lowercased(),
                  let disposition = clean(fields["Disposition"])?.lowercased() else { return }
            if typeRaw.contains("dock tile") || typeRaw.contains("spotlight") || typeRaw.contains("quicklook") { return }
            guard disposition.contains("enabled") || typeRaw.contains("login item") else { return }

            let rawURL = clean(fields["URL"])
            let resolvedPath: String
            if let rawURL, rawURL.hasPrefix("file://"), let parsed = URL(string: rawURL)?.path {
                resolvedPath = URL(fileURLWithPath: parsed).standardizedFileURL.path
            } else if let rawURL, rawURL.hasPrefix("/") {
                resolvedPath = URL(fileURLWithPath: rawURL).standardizedFileURL.path
            } else {
                resolvedPath = ""
            }
            if !resolvedPath.isEmpty && existingLocations.contains(resolvedPath) { return }
            let identifier = clean(fields["Identifier"])
            let bundleID = clean(fields["Bundle Identifier"])
            if let bundleID, existingLabels.contains(bundleID) && (typeRaw.contains("agent") || typeRaw.contains("daemon")) { return }
            if let identifier, existingLabels.contains(identifier) && (typeRaw.contains("agent") || typeRaw.contains("daemon")) { return }

            guard let label = clean(fields["Name"]) ?? bundleID ?? identifier else { return }
            let developer = clean(fields["Developer Name"])
            let owner = bundleID ?? developer
            let status: StartupItem.Status = (disposition.contains("disallowed") || disposition.contains("disabled")) ? .disabled : .loaded
            let execPath = clean(fields["Executable Path"])
            let program = (execPath?.hasPrefix("/") == true ? execPath : nil)
                ?? (resolvedPath.lowercased().hasSuffix(".app") ? resolvedPath : nil)
            let isSystem = recordUID == 0
            items.append(StartupItem(label: label, kind: .loginItem, origin: isSystem ? .local : .loginItems,
                                     location: resolvedPath, program: program, owner: owner,
                                     status: status, runAtLoad: nil, keepAlive: nil, systemProtected: isSystem))
        }

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("Records for UID ") {
                flush()
                sawRecords = true
                let rest = trimmed.dropFirst("Records for UID ".count)
                let numString = rest.split(whereSeparator: { $0 == ":" || $0.isWhitespace }).first.map(String.init)
                if let parsed = numString.flatMap(Int64.init), parsed == Int64(uid) || parsed == 0 {
                    activeUID = parsed
                } else {
                    activeUID = nil
                }
                continue
            }
            guard let targetUID = activeUID else { continue }
            if trimmed.hasPrefix("#") && trimmed.hasSuffix(":"),
               trimmed.dropFirst().dropLast().allSatisfy(\.isNumber) {
                flush()
                current = [:]
                currentUID = targetUID
                continue
            }
            guard current != nil, let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { current?[key] = value }
        }
        flush()
        return sawRecords ? items : nil
    }

    private static func keepAlive(_ value: Any?) -> Bool? {
        if let flag = value as? Bool { return flag }
        if value is [String: Any] { return true }
        return nil
    }
}
