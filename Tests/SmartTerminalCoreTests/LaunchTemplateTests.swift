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

    @Test func claudeOptions() throws {
        var c = ClaudeOptions()
        #expect(try c.environment() == [#"export PATH="$HOME/.local/bin:$PATH""#])
        #expect(c.commandLine == "command claude")
        c.model = "opus"; c.effort = "high"; c.skipPermissions = true; c.arguments = "--add-dir ~/x"
        c.context = .k200; c.compact = .at; c.compactAt = "150k"; c.cache = "1h"
        #expect(c.commandLine == "command claude --dangerously-skip-permissions --model opus --effort high --add-dir ~/x")
        #expect(try c.environment().last == "export CLAUDE_CODE_DISABLE_1M_CONTEXT=1 CLAUDE_CODE_AUTO_COMPACT_WINDOW=150000 CLAUDE_CODE_PROMPT_CACHE_TTL=1h")
        c.compact = .never; c.account = .subscription
        #expect(try c.environment()[1].hasPrefix("unset ANTHROPIC_BASE_URL "))
        #expect(try c.environment()[2].contains("DISABLE_AUTO_COMPACT=1"))
        c.account = .vertex
        #expect(throws: LaunchTemplate.Problem.noVertexProject) { try c.environment() }
        c.vertexProject = "p"; c.vertexRegion = "eu"; c.vertexKey = "~/k.json"
        #expect(try c.environment().last == "if [ -r ~/k.json ]; then GOOGLE_APPLICATION_CREDENTIALS=~/k.json; export GOOGLE_APPLICATION_CREDENTIALS; fi")
        c.compact = .at; c.compactAt = "50k"
        #expect(throws: LaunchTemplate.Problem.badCompact("50k")) { try c.environment() }
        for (text, n) in ["200k": 200_000, " 1M ": 1_000_000, "200": 200_000, "250000": 250_000] { #expect(ClaudeOptions.tokens(text) == n) }
        for text in ["", "x", "50k", "99999", "-1", "1.5M"] { #expect(ClaudeOptions.tokens(text) == nil) }
    }

    /// The whole line through real shells with a stand-in claude: a first start, then the
    /// same line again (after a reboot) goes on with the noted conversation, and one that
    /// can't be resumed starts anew.
    @Test func runningItAgainResumes() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let bin = home.appendingPathComponent(".local/bin"), fake = bin.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        // Runs the hook it is given with a SessionStart input, as Claude Code does.
        try #"""
        #!/usr/bin/env python3
        import json, os, subprocess, sys
        a = sys.argv[1:]
        r = a[a.index("--resume") + 1] if "--resume" in a else None
        print("resume" if r else "new", r or "", os.environ.get("CLAUDE_CODE_AUTO_COMPACT_WINDOW"))
        if r == "dead": sys.exit(1)
        hook = json.loads(a[a.index("--settings") + 1])["hooks"]["SessionStart"][0]["hooks"][0]["command"]
        subprocess.run(["sh", "-c", hook], input=json.dumps({"hook": 1, "session_id": "0a1b-2c", "cwd": "/"}), text=True)
        """#.write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
        var c = ClaudeOptions()
        c.compact = .at
        let t = LaunchTemplate(name: "c", place: .host, tmux: true, claude: c)
        let script = try #require(try start(t, name: "s").remote?.arguments.last)
        func go(_ shell: String) throws -> String {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: shell)
            p.arguments = ["-c", "tmux() { for a; do :; done; \(shell) -c \"$a\"; }; " + script]
            p.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"]
            p.standardOutput = out
            try p.run()
            let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return s
        }
        for shell in ["/bin/sh", "/bin/zsh"] {
            let record = home.appendingPathComponent(".local/state/smart-terminal/\(tab.uuidString)")
            try? FileManager.default.removeItem(at: record)
            #expect(try go(shell) == "new  200000\n")
            #expect(try String(contentsOf: record, encoding: .utf8).trimmingCharacters(in: .newlines) == "0a1b-2c")
            #expect(try go(shell) == "resume 0a1b-2c 200000\n")
            try "dead".write(to: record, atomically: true, encoding: .utf8)
            #expect(try go(shell) == "resume dead 200000\nnew  200000\n")
        }
    }

    @Test func settingsFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("settings.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(LocalSettings().menu.map(\.name) == ["Shell", "Claude", "Claude in tmux"])
        #expect(LocalSettings(host: host).menu.last?.name == "Claude on devbox")
        let s = LocalSettings(host: host, templates: [LaunchTemplate(name: "A", color: .blue, tmux: true)])
        try s.save(to: url)
        #expect(try LocalSettings.load(from: url) == s)
        #expect(try JSONDecoder().decode(LaunchTemplate.self, from: Data(#"{"name":"x"}"#.utf8)).folder == .current)
        try Data("{".utf8).write(to: url)
        try s.save(to: url)
        #expect(try String(contentsOf: url.appendingPathExtension("corrupt"), encoding: .utf8) == "{")
        #expect(try LocalSettings.load(from: url) == s)
    }
}

@Suite struct TemplateSummaryTests {
    @Test func saysWhatItDoes() {
        #expect(LaunchTemplate(name: "x").summary(host: nil) == "Opens a shell on this Mac, in the current tab’s folder. It ends when you close the tab.")
        var c = ClaudeOptions()
        c.model = "opus"; c.account = .vertex; c.compact = .at
        var t = LaunchTemplate(name: "x", place: .host, tmux: true, folder: .fixed, path: "~/work", claude: c)
        #expect(t.summary(host: "devbox") == "Starts Claude Code on devbox, in ~/work, using opus on Google Vertex AI. "
            + "It keeps running when you disconnect. The conversation is summarized at 200k tokens.")
        #expect(t.problem(host: nil, home: "/h") == LaunchTemplate.Problem.noHost.errorDescription)
        #expect(t.problem(host: RemoteHost(address: "devbox"), home: "/h") == LaunchTemplate.Problem.noVertexProject.errorDescription)
        t.claude = nil
        #expect(t.problem(host: RemoteHost(address: "devbox"), home: "/h") == nil)
    }

    @Test func anotherFolderKeepsTheNamePart() {
        #expect(LaunchTemplate.path("", movedTo: "~/code") == "~/code")
        #expect(LaunchTemplate.path("~/work/app", movedTo: "~/code") == "~/code")
        #expect(LaunchTemplate.path("~/work/{name}", movedTo: "~/code") == "~/code/{name}")
        #expect(LaunchTemplate.path("~/work/x-{name}/src", movedTo: "/") == "/x-{name}/src")
    }

    @Test func room() {
        var c = ClaudeOptions()
        #expect(c.room == (1_000_000, 400_000, true))
        c.context = .k200
        #expect(c.room == (200_000, 200_000, true))
        c.compact = .at; c.compactAt = "500k"
        #expect(c.room == (200_000, 200_000, false))
        c.context = .standard
        #expect(c.room == (1_000_000, 500_000, false))
        c.compact = .never
        #expect(c.room.compactsAt == nil)
        #expect([200_000, 1_000_000, 1_500_000, 150_000].map(ClaudeOptions.short) == ["200k", "1M", "1.5M", "150k"])
    }
}
