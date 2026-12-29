import Foundation
import Testing
@testable import SmartTerminalCore

@Suite struct HostRouteTests {
    private let host = RemoteHost(address: "devbox", user: "me", aliases: ["devbox-lan"])
    private let lan = HostRoute(name: "devbox-lan", keyName: "devbox")
    private let options = ["-o", "HostKeyAlias=devbox", "-o", "StrictHostKeyChecking=yes"]

    @Test func readsSSHsAnswer() {
        let e = HostRoute.Endpoint.parse("host devbox\nuser me\nhostname 10.0.0.5\nport 22\nproxycommand none\n")
        #expect(e?.host == "10.0.0.5" && e?.key == "10.0.0.5" && e?.proxied == false)
        #expect(HostRoute.Endpoint.parse("hostname box\nport 2222\nproxyjump gate\n")?.key == "[box]:2222")
        #expect(HostRoute.Endpoint.parse("hostname box\nport 2222\nproxyjump gate\n")?.proxied == true)
        #expect(HostRoute.Endpoint.parse("hostname box\nhostkeyalias other\n")?.key == "other")
        #expect(HostRoute.Endpoint.parse("") == nil)
    }

    /// There and back, and the tab stays the same session.
    @Test func aCommandGoesAnotherWay() {
        let direct = RemoteSessionRef(arguments: ["ssh", "-L", "3000:localhost:3000", "me@devbox", "-t", "tmux new-session -A -s work"])
        let other = direct.going(via: lan, to: host)
        #expect(other.arguments == ["ssh", "-L", "3000:localhost:3000"] + options + ["me@devbox-lan", "-t", "tmux new-session -A -s work"])
        #expect(other.session == "work" && host.matches(other.host))
        #expect(other.going(via: lan, to: host) == other)
        #expect(other.going(via: nil, to: host) == direct)
        #expect(direct.going(via: nil, to: host) == direct)
        // One typed by hand to the other name comes back to the address; other hosts are left alone.
        #expect(RemoteSessionRef(arguments: ["ssh", "devbox-lan", "-t", "tmux a"]).going(via: nil, to: host).arguments == ["ssh", "me@devbox", "-t", "tmux a"])
        #expect(RemoteSessionRef(arguments: ["ssh", "you@devbox", "tmux a"]).going(via: lan, to: host).arguments[5] == "you@devbox-lan")
        let elsewhere = RemoteSessionRef(arguments: ["ssh", "nas", "-t", "tmux a"])
        #expect(elsewhere.going(via: lan, to: host) == elsewhere)
    }

    @Test func pollingGoesThatWayToo() {
        let args = HostSessions.listArguments(on: host, via: lan, controlPath: "/c")
        #expect(Array(args.dropLast().suffix(5)) == options + ["me@devbox-lan"])
    }

    /// The upload script with stand-ins for tmux and ps.
    @Test func imageGoesOnlyToAClaude() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let png = home.appendingPathComponent("in"), id = UUID()
        try Data("img".utf8).write(to: png)
        let command = try #require(HostSessions.imageArguments(session: "it's", file: id, on: host, controlPath: "/c").last)
        func go(_ program: String) throws -> (Int32, String) {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            // `sh -c script sh args` with the stand-ins ahead on the PATH.
            for (n, body) in [("tmux", "[ \"$4\" = \"=it's:\" ] && echo /dev/pts/3"), ("ps", "echo zsh; echo \(program)")] {
                let f = home.appendingPathComponent(n)
                try "#!/bin/sh\n\(body)\n".write(to: f, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
            }
            p.environment = ["HOME": home.path, "PATH": home.path + ":/usr/bin:/bin"]
            p.arguments = ["-c", command]
            p.standardInput = try FileHandle(forReadingFrom: png)
            p.standardOutput = out
            try p.run()
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return (p.terminationStatus, text)
        }
        #expect(try go("vim") == (3, ""))
        for program in ["claude", "/Users/me/.local/share/claude/versions/2.1.358"] {
            let (status, path) = try go(program)
            #expect(status == 0 && path == home.path + "/.cache/smart-terminal/clip-\(id.uuidString).png")
            #expect(try String(contentsOfFile: path, encoding: .utf8) == "img")
        }
    }
}
