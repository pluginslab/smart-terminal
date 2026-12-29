import Foundation
import SmartTerminalCore

/// Which way leads to the remote host now: its address, or one of its other names while
/// that doesn't answer (a VPN that is off, at home).
@MainActor
final class HostReach {
    /// Nil is the address itself.
    private(set) var via: HostRoute?
    private var checked: (host: RemoteHost, at: Date)?
    private var waiting: [@MainActor (HostRoute?) -> Void] = []
    private var asking: RemoteHost?

    /// Finds the way, then calls `done` with it. A fresh answer is used again: for half a
    /// minute, or not at all after something failed (`force`).
    func find(_ host: RemoteHost, force: Bool = false, done: @escaping @MainActor (HostRoute?) -> Void) {
        guard !host.aliases.isEmpty, let ssh = Shell.which("ssh") else { via = nil; return done(nil) }
        if !force, let checked, checked.host == host, Date().timeIntervalSince(checked.at) < 30 { return done(via) }
        waiting.append(done)
        guard asking != host else { return }
        asking = host
        Shell.queue.async {
            let found = Self.look(host, ssh)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard self.asking == host else { return } // another host since: its answer comes
                    if self.via != found { NSLog("remote host: now by %@", found?.name ?? host.address) }
                    self.via = found
                    self.checked = (host, Date())
                    self.asking = nil
                    let all = self.waiting
                    self.waiting = []
                    all.forEach { $0(found) }
                }
            }
        }
    }

    /// Whether to look again on a listing: another way is only for as long as it's needed.
    func isStale(_ host: RemoteHost) -> Bool {
        guard via != nil, let checked else { return false }
        return checked.host != host || Date().timeIntervalSince(checked.at) > 60
    }

    private nonisolated static func look(_ host: RemoteHost, _ ssh: String) -> HostRoute? {
        func endpoint(_ name: String) -> HostRoute.Endpoint? {
            Shell.run(ssh, ["-G", name], timeout: 5).flatMap(HostRoute.Endpoint.parse)
        }
        func answers(_ e: HostRoute.Endpoint) -> Bool {
            e.proxied || Shell.run("/usr/bin/nc", ["-z", "-G", "2", e.host, String(e.port)], timeout: 3) != nil
        }
        guard let main = endpoint(host.destination), !answers(main) else { return nil }
        for name in host.aliases {
            if let e = endpoint(name), answers(e) { return HostRoute(name: name, keyName: main.key) }
        }
        return nil
    }
}
