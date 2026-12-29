import Foundation

/// An entry of the + menu: where a new tab goes and what it runs. Everything is in the
/// command the tab types, so nothing has to be installed on the host.
public struct LaunchTemplate: Codable, Equatable, Identifiable, Sendable {
    public enum Place: String, Codable, CaseIterable, Sendable { case mac, host }
    public enum SessionName: String, Codable, CaseIterable, Sendable { case ask, folder, fixed }
    /// `current`: the folder of the tab in front (on the host, the home folder).
    public enum Folder: String, Codable, CaseIterable, Sendable { case current, home, fixed, ask }

    public var id: UUID
    public var name: String
    /// An SF Symbol.
    public var symbol: String
    public var color: GroupColor?
    public var place: Place
    /// In a tmux session, which outlives the tab; else straight in the tab's shell.
    public var tmux: Bool
    public var sessionName: SessionName
    public var fixedName: String
    public var folder: Folder
    /// For `Folder.fixed`. `{name}` is the session's name, and such a folder is made when missing.
    public var path: String
    /// Runs Claude Code so; nil runs `command`.
    public var claude: ClaudeOptions?
    /// A line for the shell; `{name}` is the session's name. Empty: just the shell.
    public var command: String
    /// Runs it in a login shell, for programs only its startup files put on the PATH.
    public var loginShell: Bool
    /// Environment variables to set. Kept in settings.json as they are: no place for secrets.
    public var set: [String: String]
    public var unset: [String]
    /// On the host: ports of this Mac that lead there, "8080" or "8080:localhost:80".
    public var forwards: [String]
    /// A command that should succeed first; when it fails, `warning` is shown and the start goes on.
    public var check: String
    public var warning: String
    /// Never starts in or below these folders.
    public var blockedFolders: [String]

    public init(id: UUID = UUID(), name: String, symbol: String = "terminal", color: GroupColor? = nil, place: Place = .mac,
                tmux: Bool = false, sessionName: SessionName = .ask, fixedName: String = "", folder: Folder = .current,
                path: String = "", claude: ClaudeOptions? = nil, command: String = "", loginShell: Bool = false, set: [String: String] = [:],
                unset: [String] = [], forwards: [String] = [], check: String = "", warning: String = "", blockedFolders: [String] = []) {
        self.id = id; self.name = name; self.symbol = symbol; self.color = color; self.place = place
        self.tmux = tmux; self.sessionName = sessionName; self.fixedName = fixedName; self.folder = folder
        self.path = path; self.claude = claude; self.command = command; self.loginShell = loginShell; self.set = set
        self.unset = unset; self.forwards = forwards; self.check = check; self.warning = warning
        self.blockedFolders = blockedFolders
    }

    /// Written by hand, only the name is needed.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T { try c.decodeIfPresent(T.self, forKey: key) ?? fallback }
        self.init(id: try get(.id, UUID()), name: try c.decode(String.self, forKey: .name), symbol: try get(.symbol, "terminal"),
                  color: try c.decodeIfPresent(GroupColor.self, forKey: .color), place: try get(.place, .mac),
                  tmux: try get(.tmux, false), sessionName: try get(.sessionName, .ask), fixedName: try get(.fixedName, ""),
                  folder: try get(.folder, .current), path: try get(.path, ""),
                  claude: try c.decodeIfPresent(ClaudeOptions.self, forKey: .claude), command: try get(.command, ""),
                  loginShell: try get(.loginShell, false), set: try get(.set, [:]), unset: try get(.unset, []),
                  forwards: try get(.forwards, []), check: try get(.check, ""), warning: try get(.warning, ""),
                  blockedFolders: try get(.blockedFolders, []))
    }

    /// What the + menu offers until you make your own.
    public static func defaults(host: RemoteHost?) -> [LaunchTemplate] {
        // Fixed ids: the list is made anew each time it's asked for.
        func id(_ n: Int) -> UUID { UUID(uuidString: "00000000-0000-4000-8000-00000000000\(n)")! }
        var all = [LaunchTemplate(id: id(1), name: "Shell"),
                   LaunchTemplate(id: id(2), name: "Claude", symbol: "asterisk", claude: ClaudeOptions()),
                   LaunchTemplate(id: id(3), name: "Claude in tmux", symbol: "asterisk", tmux: true, sessionName: .folder, claude: ClaudeOptions())]
        if let host {
            all.append(LaunchTemplate(id: id(4), name: "Claude on \(host.name)", symbol: "server.rack", place: .host, tmux: true,
                                      folder: .home, claude: ClaudeOptions()))
        }
        return all
    }

    // MARK: - Starting

    public enum Problem: LocalizedError, Equatable {
        case noHost, noName, blocked(String), badPort(String), badVariable(String), badCompact(String), noVertexProject, unreadable

        public var errorDescription: String? {
            switch self {
            case .noHost: "This template runs on a remote host, and none is set up. Add it in Settings."
            case .noName: "The session needs a name."
            case .blocked(let f): "This template doesn’t start in \(f)."
            case .badPort(let p): "“\(p)” isn’t a port to forward. Write 8080, or 8080:localhost:80."
            case .badVariable(let v): "“\(v)” can’t be the name of an environment variable."
            case .badCompact(let s): "“\(s)” isn’t a size to compact at. Write 200k, or anything from 100k up."
            case .noVertexProject: "Google Vertex AI needs a project and a region."
            case .unreadable: "The session’s name couldn’t be read back from the command. Does the check mention tmux?"
            }
        }
    }

    /// A start worked out: the line the tab types, and what the tab stands for.
    public struct Launch: Codable, Equatable, Sendable {
        public var command: String
        /// The tab's own folder, on this Mac.
        public var cwd: String?
        /// The tmux session, by its shared name (see HostSessions).
        public var session: String?
        public var remote: RemoteSessionRef?
    }

    /// A name tmux keeps as it is and the app can read back out of a command.
    public static func cleanName(_ s: String) -> String {
        let mapped = s.trimmingCharacters(in: .whitespacesAndNewlines).map { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" ? $0 : "-" }
        return String(mapped.drop { $0 == "-" })
    }

    /// `name`: what was asked for (`SessionName.ask`). `folder`: the asked one, or the
    /// current tab's. `tab`: the tab's id, which the session on this Mac is told.
    public func launch(name asked: String = "", folder given: String? = nil, host: RemoteHost?, home: String, tab: UUID) throws -> Launch {
        let onHost = place == .host
        guard !onHost || host != nil else { throw Problem.noHost }
        for v in Array(set.keys) + unset where v.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) == nil {
            throw Problem.badVariable(v)
        }

        // The folder's name may be the session's, or the session's part of the folder's.
        func folder(_ session: String) -> String {
            let f = switch self.folder {
            case .home: "~"
            case .current: onHost ? "~" : given ?? "~"
            case .ask: given ?? "~"
            case .fixed: path.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "{name}", with: session)
            }
            return Self.tidy(f.isEmpty ? "~" : f, home: onHost ? nil : home)
        }
        var session = ""
        if tmux {
            let wanted = switch sessionName {
            case .ask: asked
            case .fixed: fixedName
            case .folder: Self.lastPart(folder(""))
            }
            session = Self.cleanName(wanted)
            if session.isEmpty { throw Problem.noName }
        }
        let dir = folder(session)
        for b in blockedFolders.map({ Self.tidy($0, home: onHost ? nil : home) }) where !b.isEmpty {
            // The host's home, written out, is the same folder as ~.
            let there = onHost ? Self.homeAsTilde(dir) : dir, no = onHost ? Self.homeAsTilde(b) : b
            if there == no || there.hasPrefix(no.hasSuffix("/") ? no : no + "/") { throw Problem.blocked(b) }
        }

        let run = try body(session, start: tab)
        let madeHere = self.folder == .fixed && path.contains("{name}")
        let make = madeHere ? "mkdir -p \(HostSessions.quotePath(dir)); " : ""
        var line = check.isEmpty ? "" : "{ \(check); } >/dev/null 2>&1 || echo \(TmuxKill.quote(warning.isEmpty ? "\(name): the check before the start failed" : warning)); "
        line += make
        if tmux {
            line += "tmux new-session -A -s \(AgentSessionRef.shellQuote(session)) -c \(HostSessions.quotePath(dir))"
            if !onHost { line += " -e SMART_TERMINAL_TAB=\(tab.uuidString)" }
            if !run.isEmpty { line += " " + TmuxKill.quote(run) }
        } else if onHost {
            line += "cd \(HostSessions.quotePath(dir)) && " + (run.isEmpty ? #"exec "$SHELL" -l"# : run)
        } else {
            line += run
        }
        guard onHost, let host else {
            // The tab's shell starts in the folder itself, unless it is made only now.
            if madeHere, !tmux { line = make + "cd \(HostSessions.quotePath(dir))" + (run.isEmpty ? "" : " && " + run) }
            return Launch(command: line, cwd: madeHere ? home : dir, session: tmux ? HostSessions.macPrefix + session : nil)
        }
        let ref = RemoteSessionRef(arguments: ["ssh"] + (try forwards.flatMap { ["-L", try Self.forward($0)] }) + [host.destination, "-t", line])
        guard tmux else { return Launch(command: ref.command) }
        // The app finds the session again by reading this command.
        guard ref.session == session, RemoteSessionRef.from(sshArguments: ref.arguments) != nil else { throw Problem.unreadable }
        return Launch(command: ref.command, session: session, remote: ref)
    }

    /// The command with its environment, in a login shell if wanted.
    private func body(_ session: String, start: UUID) throws -> String {
        var parts = try claude?.environment() ?? []
        if !unset.isEmpty { parts.append("unset " + unset.joined(separator: " ")) }
        if !set.isEmpty {
            parts.append("export " + set.sorted { $0.key < $1.key }.map { "\($0.key)=\(AgentSessionRef.shellQuote($0.value))" }.joined(separator: " "))
        }
        if let claude {
            parts.append(tmux ? claude.resumingCommandLine(start: start) : claude.commandLine)
            let line = parts.joined(separator: "; ")
            return loginShell ? #""$SHELL" -lc "# + TmuxKill.quote(line) : line
        }
        let c = command.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "{name}", with: session)
        if !c.isEmpty { parts.append(loginShell ? #""$SHELL" -lc "# + TmuxKill.quote(c) : c) }
        // In tmux and over ssh the line is all there is: end in a shell, not at once.
        else if !parts.isEmpty, tmux || place == .host { parts.append(#"exec "$SHELL""#) }
        return parts.joined(separator: "; ")
    }

    private static func forward(_ s: String) throws -> String {
        let p = s.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        func port(_ s: String) -> Bool { Int(s).map { (1...65535).contains($0) } ?? false }
        if p.count == 1, port(p[0]) { return "\(p[0]):localhost:\(p[0])" }
        if p.count == 3, port(p[0]), port(p[2]), !p[1].isEmpty, !p[1].contains(where: \.isWhitespace) { return p.joined(separator: ":") }
        throw Problem.badPort(s)
    }

    /// Without "..", "//" and a "/" at the end; on this Mac (`home`) also without "~".
    private static func tidy(_ path: String, home: String?) -> String {
        var p = path.trimmingCharacters(in: .whitespaces)
        if p.isEmpty { return "" }
        if let home, p == "~" || p.hasPrefix("~/") { p = home + p.dropFirst() }
        let absolute = p.hasPrefix("/")
        var out: [Substring] = []
        for part in p.split(separator: "/") where part != "." {
            if part == "..", let last = out.last, last != "..", last != "~" { out.removeLast() } else { out.append(part) }
        }
        return (absolute ? "/" : "") + out.joined(separator: "/")
    }

    /// `path` in another folder: a part with `{name}`, and what follows it, is kept.
    public static func path(_ path: String, movedTo folder: String) -> String {
        let parts = path.split(separator: "/")
        guard let i = parts.firstIndex(where: { $0.contains("{name}") }) else { return folder }
        return (folder == "/" ? "" : folder) + "/" + parts[i...].joined(separator: "/")
    }

    private static func homeAsTilde(_ p: String) -> String {
        RemoteTmuxSession(name: "", activity: .distantPast, attached: 0, path: p).displayPath
    }

    private static func lastPart(_ p: String) -> String {
        let last = p.split(separator: "/").last.map(String.init) ?? ""
        return last == "~" || last.isEmpty ? "home" : last
    }
}
