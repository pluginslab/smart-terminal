import Foundation
import Observation
import SmartTerminalCore

/// The remote host's tmux sessions, or with `onMac` this Mac's own (default server, names
/// with HostSessions.macPrefix), most recently active first. Refreshed by whoever
/// shows them (the columns layout polls while on screen), off the main thread; a host
/// that can't be reached just lists nothing.
@MainActor
@Observable
final class HostSessionStore {
    private(set) var sessions: [RemoteTmuxSession] = []
    @ObservationIgnored let onMac: Bool
    /// Sessions that were listed and now aren't: closed from another device, or exited.
    @ObservationIgnored var onEnded: ((Set<String>) -> Void)?
    @ObservationIgnored private var lastListed: [RemoteTmuxSession] = []

    init(onMac: Bool = false) { self.onMac = onMac }
    /// The last listing failed (no network, Tailscale down, the key not there).
    private(set) var unreachable = false
    /// The other name the host is reached by now; nil by its address.
    private(set) var route: String?
    /// `/rename` in a Claude on the host: its tmux session and the new name.
    @ObservationIgnored var onRename: ((_ session: String, _ name: String) -> Void)?
    @ObservationIgnored private var renames = RenameTracker()
    @ObservationIgnored private var inFlight = false
    @ObservationIgnored let reach = HostReach()
    @ObservationIgnored private var lastAsked = Date.distantPast

    /// Lists the host's sessions again. Every window's columns poll, so calls closer
    /// together than 8 seconds are dropped unless `force`d.
    func refresh(force: Bool = false) {
        if onMac { return refreshMac() }
        guard let host = HostSessions.host, !inFlight, force || Date().timeIntervalSince(lastAsked) > 8, let ssh = Shell.which("ssh") else { return }
        inFlight = true
        lastAsked = Date()
        if reach.isStale(host) { reach.find(host, force: true) { _ in } }
        let via = reach.via
        let args = HostSessions.listArguments(on: host, via: via, controlPath: Self.controlPath())
        Shell.queue.async {
            let output = Shell.run(ssh, args, timeout: 10)
            let listed = output.map(RemoteTmuxSession.parse)
            let claudes = output.map(HostSessions.claudes)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard host == HostSessions.host else { return } // asked before it changed
                    self.received(listed)
                    if listed == nil {
                        self.reach.find(host) { if $0 != via { self.refresh(force: true) } }
                    }
                    guard let claudes else { return }
                    for (session, name) in self.renames.observe(claudes) { self.onRename?(session, name) }
                }
            }
        }
    }

    private func refreshMac() {
        guard !inFlight, let tmux = Shell.which("tmux") else { return }
        inFlight = true
        Shell.queue.async {
            // Fails when no server runs: no sessions.
            let output = Shell.run(tmux, ["list-sessions", "-F", RemoteTmuxSession.format], timeout: 5) ?? ""
            DispatchQueue.main.async { MainActor.assumeIsolated { self.received(HostSessions.parseMac(output)) } }
        }
    }

    /// Ends a session on this Mac, on any tmux server, and whatever runs in it.
    static func killOnMac(_ ref: TmuxSessionRef, done: @escaping @MainActor (Bool) -> Void) {
        guard let tmux = Shell.which("tmux") else { return done(false) }
        Shell.queue.async {
            // Noted first: what ignores tmux's hangup would live on with no session.
            let panes = Shell.run(tmux, ref.socketArgs + ["list-panes", "-s", "-t", "=" + ref.session, "-F", "#{pane_pid}"]) ?? ""
            let doomed = panes.split(separator: "\n").compactMap { pid_t($0) }.flatMap(ProcessReaper.tree)
            Shell.run(tmux, ref.socketArgs + ["kill-session", "-t", "=" + ref.session])
            let ok = !TmuxProbe.hasSession(ref)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(ok) } }
            if ok { ProcessReaper.hangUp(doomed, grace: 2, wait: true) }
        }
    }

    /// Ends a session on the host and whatever runs in it; false when it's still there
    /// or the host didn't answer.
    func kill(_ name: String, done: @escaping @MainActor (Bool) -> Void) {
        if onMac {
            return Self.killOnMac(TmuxSessionRef(session: HostSessions.tmuxName(name))) { ok in
                if ok { self.forget(name) }
                done(ok)
            }
        }
        guard let host = HostSessions.host, let ssh = Shell.which("ssh") else { return done(false) }
        let args = HostSessions.killArguments(name, on: host, via: reach.via, controlPath: Self.controlPath())
        Shell.queue.async {
            let ok = Shell.run(ssh, args, timeout: 15) != nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if ok { self.forget(name) }
                    self.refresh(force: true)
                    done(ok)
                }
            }
        }
    }

    /// Another host was set up: what is listed isn't its, and has not ended either.
    func hostChanged() {
        sessions = []
        lastListed = []
        unreachable = false
        inFlight = false
        renames = RenameTracker()
        refresh(force: true)
    }

    private func forget(_ name: String) {
        sessions.removeAll { $0.name == name }
        lastListed.removeAll { $0.name == name }
    }

    private func received(_ listed: [RemoteTmuxSession]?) {
        inFlight = false
        if route != reach.via?.name { route = reach.via?.name }
        let now = (listed ?? []).sorted { $0.activity > $1.activity }
        if now != sessions { sessions = now }
        if unreachable != (listed == nil) { unreachable = listed == nil }
        guard let listed else { return }
        let ended = HostSessions.ended(before: lastListed, now: listed)
        lastListed = listed
        if !ended.isEmpty { onEnded?(ended) }
    }

    /// The shared connection's socket. Under 104 bytes (the limit for a socket's
    /// path), and its folder must exist before ssh can create it.
    nonisolated static func controlPath() -> String {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/cm").path
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return dir + "/smartterminal-%C"
    }
}
