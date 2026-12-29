import Foundation
import Synchronization

/// A machine reached over ssh whose tmux sessions the apps list.
public struct RemoteHost: Codable, Equatable, Sendable {
    /// What ssh is given: a name (also one from ~/.ssh/config) or an IP address. The iPhone
    /// and iPad use it too, so for those it must be a name or address they can reach.
    public var address: String
    /// Without one, ssh decides (its config, else your login name).
    public var user: String?
    /// Other names your own ssh commands use for the same machine, say an entry in
    /// ~/.ssh/config for its address at home. A tab on one of them is on this host.
    public var aliases: [String]
    /// The folder a new session starts in, as the host's shell reads it (`~/work`).
    public var folder: String?
    /// What a new session runs (`{name}` is its name); the login shell when not given.
    public var command: String?

    public init(address: String, user: String? = nil, aliases: [String] = [], folder: String? = nil, command: String? = nil) {
        self.address = address; self.user = user; self.aliases = aliases; self.folder = folder; self.command = command
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String? {
            let s = try c.decodeIfPresent(String.self, forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return s?.isEmpty == false ? s : nil
        }
        address = try text(.address) ?? ""
        user = try text(.user)
        folder = try text(.folder)
        command = try text(.command)
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
        guard isValid else {
            throw DecodingError.dataCorruptedError(forKey: .address, in: c, debugDescription: "not a host's address or user name")
        }
    }

    /// ssh would read a leading "-" as an option.
    public var isValid: Bool {
        func ok(_ s: String) -> Bool { !s.isEmpty && !s.hasPrefix("-") && !s.contains(where: { $0.isWhitespace || $0 == "@" }) }
        return ok(address) && (user.map(ok) ?? true)
    }

    /// `user@address`, or the address alone.
    public var destination: String { (user.map { $0 + "@" } ?? "") + address }

    /// Shown for it: the first part of its name, an IP address whole.
    public var name: String { Self.shortName(address) }

    public static func shortName(_ address: String) -> String {
        isIP(address) ? address : address.split(separator: ".").first.map(String.init) ?? address
    }

    private static func isIP(_ s: String) -> Bool {
        s.contains(":") || s.allSatisfy { $0 == "." || ("0"..."9").contains($0) }
    }

    /// Whether an ssh destination (without the user) is this machine: its address, an
    /// alias, or the same name with or without its domain.
    public func matches(_ destination: String?) -> Bool {
        guard let d = destination?.lowercased(), !d.isEmpty else { return false }
        return ([address] + aliases).map { $0.lowercased() }.contains { known in
            if d == known { return true }
            guard !Self.isIP(d), !Self.isIP(known), d.contains(".") != known.contains(".") else { return false }
            return Self.shortName(d) == Self.shortName(known)
        }
    }
}

/// What is particular to your setup: `settings.json` in the app's support folder, read at
/// launch and written by the Settings window. Without the file there is no host, and nothing asks for one.
public struct LocalSettings: Codable, Equatable, Sendable {
    public var host: RemoteHost?
    /// Your own commands that connect to a tmux session ("work" for `work api`). A tab one
    /// of them runs in is named after its session, as with ssh and tmux themselves.
    public var launchers: [String]
    /// The + menu; nil until you change it (see LaunchTemplate.defaults).
    public var templates: [LaunchTemplate]?

    public init(host: RemoteHost? = nil, launchers: [String] = [], templates: [LaunchTemplate]? = nil) {
        self.host = host; self.launchers = launchers; self.templates = templates
    }

    /// What the + menu shows.
    public var menu: [LaunchTemplate] { templates ?? LaunchTemplate.defaults(host: host) }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        host = try c.decodeIfPresent(RemoteHost.self, forKey: .host)
        launchers = try c.decodeIfPresent([String].self, forKey: .launchers) ?? []
        templates = try c.decodeIfPresent([LaunchTemplate].self, forKey: .templates)
    }

    /// Nil when there is no file. Throws when there is one that can't be read.
    public static func load(from url: URL) throws -> LocalSettings? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(LocalSettings.self, from: Data(contentsOf: url))
    }

    /// A file that can't be read is kept aside, not written over.
    public func save(to url: URL) throws {
        let fm = FileManager.default
        do { _ = try Self.load(from: url) } catch {
            let aside = url.appendingPathExtension("corrupt")
            try? fm.removeItem(at: aside)
            try fm.moveItem(at: url, to: aside)
        }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(self).write(to: url, options: .atomic)
    }

    private static let shared = Mutex(LocalSettings())

    /// The settings in use, on any thread.
    public static var current: LocalSettings {
        get { shared.withLock { $0 } }
        set { shared.withLock { $0 = newValue } }
    }
}
