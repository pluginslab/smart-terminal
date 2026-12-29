import Foundation
import Testing
@testable import SmartTerminalCore

@Suite struct LaunchTemplateTests {
    private let host = RemoteHost(address: "devbox", user: "me")
    private let tab = UUID()

    private func start(_ t: LaunchTemplate, name: String = "", folder: String? = nil) throws -> LaunchTemplate.Launch {
        try t.launch(name: name, folder: folder, host: host, home: "/Users/me", tab: tab)
    }

    @Test func plainShellAndCommandHere() throws {
        #expect(try start(LaunchTemplate(name: "Shell"), folder: "/tmp/x") == .init(command: "", cwd: "/tmp/x"))
        #expect(try start(LaunchTemplate(name: "C", folder: .home, command: "claude", unset: ["A", "B"]))
            == .init(command: "unset A B; claude", cwd: "/Users/me"))
    }

    @Test func tmuxHere() throws {
        let l = try start(LaunchTemplate(name: "C", tmux: true, sessionName: .folder, command: "claude", set: ["K": "a b"]), folder: "/src/my app")
        #expect(l.command == "tmux new-session -A -s my-app -c '/src/my app' -e SMART_TERMINAL_TAB=\(tab.uuidString) 'export K='\\''a b'\\''; claude'")
        #expect(l.session == "mac:my-app" && l.remote == nil && l.cwd == "/src/my app")
    }

    /// The tab's command reads back as that session, so Reconnect works.
    @Test func tmuxOnTheHost() throws {
        let t = LaunchTemplate(name: "Work", place: .host, tmux: true, folder: .fixed, path: "~/work/{name}", command: "run {name}",
                               forwards: ["3000", "8080:localhost:80"], check: "login-ok", warning: "it's out")
        let l = try start(t, name: "api v2")
        #expect(l.remote?.arguments == ["ssh", "-L", "3000:localhost:3000", "-L", "8080:localhost:80", "me@devbox", "-t",
            "{ login-ok; } >/dev/null 2>&1 || echo 'it'\\''s out'; mkdir -p ~/work/api-v2; tmux new-session -A -s api-v2 -c ~/work/api-v2 'run api-v2'"])
        #expect(l.session == "api-v2" && l.remote?.host == "devbox")
        #expect(throws: LaunchTemplate.Problem.noName) { try start(t, name: " . ") }
        var bad = t
        bad.check = "tmux has-session -t x"
        #expect(throws: LaunchTemplate.Problem.unreadable) { try start(bad, name: "a") }
        bad = t
        for p in ["0", "x", "1:2", "1:a b:2"] {
            bad.forwards = [p]
            #expect(throws: LaunchTemplate.Problem.badPort(p)) { try start(bad, name: "a") }
        }
    }

    @Test func directOnTheHost() throws {
        #expect(try start(LaunchTemplate(name: "S", place: .host)).command == #"ssh me@devbox -t 'cd ~ && exec "$SHELL" -l'"#)
        let l = try start(LaunchTemplate(name: "S", place: .host, command: "top", loginShell: true))
        #expect(l.command.contains(#""$SHELL" -lc "#) && l.session == nil && l.remote == nil)
        #expect(throws: LaunchTemplate.Problem.noHost) {
            try LaunchTemplate(name: "S", place: .host).launch(host: nil, home: "/", tab: tab)
        }
    }

    @Test func blockedFolders() throws {
        var t = LaunchTemplate(name: "P", command: "claude", blockedFolders: ["~/client/", ""])
        for f in ["/Users/me/client", "/Users/me/client/a", "/Users/me/x/../client", "~/client/b"] {
            #expect(throws: LaunchTemplate.Problem.blocked("/Users/me/client"), "\(f)") { try start(t, folder: f) }
        }
        #expect(try start(t, folder: "/Users/me/clients").cwd == "/Users/me/clients")
        t.place = .host; t.folder = .fixed
        for f in ["~/client/a", "/home/me/client", "~/x/../client"] {
            t.path = f
            #expect(throws: LaunchTemplate.Problem.blocked("~/client"), "\(f)") { try start(t) }
        }
        t.path = "~/work"
        #expect(throws: Never.self) { try start(t) }
    }

    @Test func variableNamesAreNotShellCode() {
        #expect(throws: LaunchTemplate.Problem.badVariable("A;x")) { try start(LaunchTemplate(name: "x", unset: ["A;x"])) }
        #expect(throws: LaunchTemplate.Problem.badVariable("$(x)")) { try start(LaunchTemplate(name: "x", set: ["$(x)": "1"])) }
    }

    /// What a real sh makes of the quoting: ssh's one argument, then tmux's.
    @Test func quotingSurvivesTwoShells() throws {
        let t = LaunchTemplate(name: "q", place: .host, tmux: true, command: #"printf %s "it's $A""#, set: ["A": "x'y $HOME"])
        let script = try #require(try start(t, name: "s").remote?.arguments.last)
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", #"tmux() { for a; do :; done; sh -c "$a"; }; "# + script]
        p.standardOutput = out
        try p.run()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        #expect(text == "it's x'y $HOME")
    }

    @Test func settingsFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("settings.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(LocalSettings().menu.map(\.name) == ["Shell", "Claude", "Claude in tmux"])
        #expect(LocalSettings(host: host).menu.last?.name == "tmux on devbox")
        let s = LocalSettings(host: host, launchers: ["w"], templates: [LaunchTemplate(name: "A", color: .blue, tmux: true)])
        try s.save(to: url)
        #expect(try LocalSettings.load(from: url) == s)
        #expect(try JSONDecoder().decode(LaunchTemplate.self, from: Data(#"{"name":"x"}"#.utf8)).folder == .current)
        try Data("{".utf8).write(to: url)
        try s.save(to: url)
        #expect(try String(contentsOf: url.appendingPathExtension("corrupt"), encoding: .utf8) == "{")
        #expect(try LocalSettings.load(from: url) == s)
    }
}
