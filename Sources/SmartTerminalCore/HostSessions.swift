import Foundation

/// A tmux session on the remote host, from `tmux list-sessions` there.
public struct RemoteTmuxSession: Equatable, Hashable, Sendable, Identifiable {
    public var name: String
    /// When something last happened in it.
    public var activity: Date
    /// How many clients are attached right now (the iPad, ssh in Terminal.app…).
    public var attached: Int
    /// The folder of its active pane, as the host spells it.
    public var path: String

    public var id: String { name }

    public init(name: String, activity: Date, attached: Int, path: String) {
        self.name = name; self.activity = activity; self.attached = attached; self.path = path
    }

    /// Fields for `list-sessions -F`, tab-separated, parsed by `parse`. The name goes
    /// last so one with a tab in it still comes through whole.
    public static let format = "#{session_activity}\t#{session_attached}\t#{pane_current_path}\t#{session_name}"

    public static func parse(_ output: String) -> [RemoteTmuxSession] {
        output.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            let f = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4, !f[3].isEmpty, let stamp = TimeInterval(f[0]) else { return nil }
            return RemoteTmuxSession(name: f[3], activity: Date(timeIntervalSince1970: stamp),
                                     attached: Int(f[1]) ?? 0, path: f[2])
        }
    }

    /// The folder with the home directory as `~` (`/home/me/work` → `~/work`).
    public var displayPath: String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 3, parts[0].isEmpty, parts[1] == "home" || parts[1] == "Users", !parts[2].isEmpty
        else { return path }
        return (["~"] + parts.dropFirst(3)).joined(separator: "/")
    }
}

/// The remote host's tmux sessions, whoever started them: ssh in another terminal,
/// a script, the iPad and Android apps. The ones no tab shows are listed too, in their
/// group or in Ungrouped.
public enum HostSessions {
    /// The host whose sessions are watched; nil when none is set up (see LocalSettings).
    public static var host: RemoteHost? { LocalSettings.current.host }

    /// Whether an ssh destination is that host.
    public static func isHost(_ destination: String?) -> Bool { host?.matches(destination) ?? false }

    /// Where a session runs, for texts, by its shared name.
    public static func place(of name: String) -> String {
        isOnMac(name) ? "this Mac" : host?.name ?? "the remote host"
    }

    /// How the groups shared between devices name the MacBook's own tmux sessions
    /// ("mac:notes"), apart from the remote host's. tmux names can't hold ":".
    public static let macPrefix = "mac:"

    /// The sessions a tab refers to, by their shared names: the host's live one, then its
    /// saved one, then the tmux session on this Mac (its default server, the one the iPad
    /// lists). The host's come first as in TabRecovery: a tab can still hold a local
    /// session from before its work moved there.
    public static func sessions(of tab: TerminalTab, live: [UUID: RemoteSessionRef]) -> [String] {
        func onHost(_ ref: RemoteSessionRef?) -> String? { ref.flatMap { isHost($0.host) ? $0.session : nil } }
        let local = tab.tmuxSession.flatMap { $0.socketArgs.isEmpty ? macPrefix + $0.session : nil }
        return [onHost(live[tab.id]), onHost(tab.remoteSession), local].compactMap { $0 }
    }

    /// The session a tab stands for, by its shared name; nil for a plain shell.
    public static func session(of tab: TerminalTab, live: [UUID: RemoteSessionRef]) -> String? {
        sessions(of: tab, live: live).first
    }

    public static func isOnMac(_ name: String) -> Bool { name.hasPrefix(macPrefix) }

    /// What tmux itself calls a session, given its shared name.
    public static func tmuxName(_ name: String) -> String {
        isOnMac(name) ? String(name.dropFirst(macPrefix.count)) : name
    }

    /// `tmux list-sessions` on this Mac, under the shared names.
    public static func parseMac(_ output: String) -> [RemoteTmuxSession] {
        RemoteTmuxSession.parse(output).map { s in
            var s = s
            s.name = macPrefix + s.name
            return s
        }
    }

    /// Sessions that ended between two listings of the same host. An empty listing
    /// says nothing: that is a host that restarted, and its tabs can bring theirs back.
    public static func ended(before: [RemoteTmuxSession], now: [RemoteTmuxSession]) -> Set<String> {
        now.isEmpty ? [] : Set(before.map(\.name)).subtracting(now.map(\.name))
    }

    /// What a tab's row is called in the shared order: its session, else the tab itself.
    public static func rowKey(of tab: TerminalTab, live: [UUID: RemoteSessionRef]) -> String {
        sessions(of: tab, live: live).first ?? "tab:" + tab.id.uuidString
    }

    /// Arguments for `ssh` that list the host's sessions, and the Claudes in them that
    /// were given a name (see `claudes(in:)`). Never prompts (BatchMode) or
    /// hangs on a dead network (ConnectTimeout). The connection is shared and kept for
    /// a while (`controlPath`): the key is a YubiKey, which signs for one ssh at a time,
    /// so a poll that connected afresh every few seconds could collide with yours.
    public static func listArguments(on host: RemoteHost, via: HostRoute? = nil, controlPath: String) -> [String] {
        sshArguments(host, via, controlPath: controlPath, "tmux list-sessions -F \(AgentSessionRef.shellQuote(RemoteTmuxSession.format)) || exit; "
            + namedClaudes)
    }

    /// Arguments for `ssh` that end the session `name` and what runs in it (see TmuxKill).
    /// Succeeds only when the session is gone afterwards.
    public static func killArguments(_ name: String, on host: RemoteHost, via: HostRoute? = nil, controlPath: String) -> [String] {
        sshArguments(host, via, controlPath: controlPath, TmuxKill.command(session: name)
            + "; ! tmux has-session -t \(TmuxKill.quote("=" + name)) 2>/dev/null")
    }

    private static func sshArguments(_ host: RemoteHost, _ via: HostRoute?, controlPath: String, _ command: String) -> [String] {
        ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
         "-o", "ControlMaster=auto", "-o", "ControlPath=\(controlPath)", "-o", "ControlPersist=10m",
         // A connection that went dead is noticed, not kept for hours.
         "-o", "ServerAliveInterval=15"] + destination(host, via) + [command]
    }

    /// The host in an ssh command, by its own address or another way.
    static func destination(_ host: RemoteHost, _ via: HostRoute?) -> [String] {
        guard let via else { return [host.destination] }
        return via.options + [(host.user.map { $0 + "@" } ?? "") + via.name]
    }

    /// Arguments for `ssh` that store the PNG on its input there and print the file's path;
    /// only when a Claude runs in the session's front pane, else exit status 3. Ones older
    /// than a week go.
    public static func imageArguments(session: String, file: UUID, on host: RemoteHost, via: HostRoute? = nil, controlPath: String) -> [String] {
        let script = #"""
            t=$(tmux display-message -p -t "=$1:" '#{pane_tty}') && [ -n "$t" ] || exit 3
            ps -t "${t#/dev/}" -o comm= | grep -qE '(^|/)claude$|(^|/)[0-9]+\.[0-9]+\.[0-9]+$' || exit 3
            umask 077; d="$HOME/.cache/smart-terminal"; mkdir -p "$d" || exit 1
            find "$d" -name 'clip-*.png' -mtime +7 -exec rm -f {} + 2>/dev/null
            cat > "$d/clip-$2.png" && [ -s "$d/clip-$2.png" ] && printf %s "$d/clip-$2.png"
            """#
        return sshArguments(host, via, controlPath: controlPath,
                            "sh -c \(TmuxKill.quote(script)) sh \(TmuxKill.quote(session)) \(file.uuidString)")
    }

    /// What a tab runs to attach to `name` (or, should it have just ended, to a new shell):
    /// `tmux new-session -A` over `ssh -t`, so the tab is a remote tab like one you
    /// connected by hand and Reconnect works after a restart.
    public static func attachRef(_ name: String, on host: RemoteHost) -> RemoteSessionRef {
        let tmux = "tmux new-session -A -s \(AgentSessionRef.shellQuote(name))"
        return RemoteSessionRef(arguments: ["ssh", host.destination, "-t", tmux])
    }

    /// Quoted for a shell, which still expands a leading `~/`.
    static func quotePath(_ path: String) -> String {
        if path == "~" { return path }
        guard path.hasPrefix("~/") else { return AgentSessionRef.shellQuote(path) }
        let rest = String(path.dropFirst(2))
        return "~/" + (rest.isEmpty ? "" : AgentSessionRef.shellQuote(rest))
    }
}
