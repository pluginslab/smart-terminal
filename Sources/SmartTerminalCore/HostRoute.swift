import Foundation

/// Another way to the remote host, for when its address doesn't answer: one of its other
/// names. The machine there must show the host key known for the address, so whatever has
/// that LAN address in some other network is refused.
public struct HostRoute: Equatable, Sendable {
    public var name: String
    /// What the host's key is filed under in known_hosts.
    public var keyName: String
    public init(name: String, keyName: String) { self.name = name; self.keyName = keyName }

    var options: [String] { ["-o", "HostKeyAlias=\(keyName)", "-o", "StrictHostKeyChecking=yes"] }

    /// Where ssh would connect for a destination, from `ssh -G`.
    public struct Endpoint: Equatable, Sendable {
        public var host: String
        public var port: Int
        /// Through another machine: whether it answers can't be seen from here.
        public var proxied: Bool
        public var keyName: String { port == 22 ? host : "[\(host)]:\(port)" }

        public static func parse(_ output: String) -> Endpoint? {
            var e = Endpoint(host: "", port: 22, proxied: false)
            var alias: String?
            for line in output.split(separator: "\n") {
                let f = line.split(separator: " ", maxSplits: 1).map(String.init)
                guard f.count == 2 else { continue }
                switch f[0] {
                case "hostname": e.host = f[1]
                case "port": e.port = Int(f[1]) ?? 22
                case "proxyjump", "proxycommand": if f[1] != "none" { e.proxied = true }
                case "hostkeyalias": alias = f[1]
                default: break
                }
            }
            if let alias { e.alias = alias }
            return e.host.isEmpty ? nil : e
        }

        var alias: String?
        public var key: String { alias ?? keyName }
    }
}

extension RemoteSessionRef {
    /// The same command by the way that works now: `via`, or (nil) the host's own address.
    public func going(via: HostRoute?, to host: RemoteHost) -> RemoteSessionRef {
        guard let i = destinationIndex, host.matches(self.host) else { return self }
        var a = arguments
        // A user given in the command stays.
        let user = a[i].contains("@") ? a[i].split(separator: "@").first.map { $0 + "@" } ?? "" : host.user.map { $0 + "@" } ?? ""
        a[i] = user + (via?.name ?? host.address)
        // Options an earlier way put there go first.
        var j = i - 1
        while j >= 2 {
            if a[j - 1] == "-o", a[j].hasPrefix("HostKeyAlias=") || a[j] == "StrictHostKeyChecking=yes" { a.removeSubrange((j - 1)...j); j -= 2 } else { j -= 1 }
        }
        if let via, let k = RemoteSessionRef(arguments: a).destinationIndex { a.insert(contentsOf: via.options, at: k) }
        return RemoteSessionRef(arguments: a)
    }
}
