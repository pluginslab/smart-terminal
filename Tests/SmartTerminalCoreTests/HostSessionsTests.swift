import Foundation
import Testing
@testable import SmartTerminalCore

/// The one host every test that needs one uses: suites run side by side and the current
/// settings are shared, so no test may set others.
let testHost = RemoteHost(address: "devbox", aliases: ["devbox-lan"], folder: "~/work", command: "claude --verbose")
func useTestHost() { LocalSettings.current = LocalSettings(host: testHost, launchers: ["work"]) }

@Suite struct HostSessionsTests {
    init() { useTestHost() }

    private func session(_ name: String, at t: TimeInterval = 0, attached: Int = 0) -> RemoteTmuxSession {
        RemoteTmuxSession(name: name, activity: Date(timeIntervalSince1970: t), attached: attached, path: "/home/p")
    }

    @Test func parsesListSessions() {
        let out = "1794668927\t0\t/home/me/work\tapi\n"
            + "1794669151\t1\t/home/me\tipad-1\n"
            + "not-a-time\t0\t/x\tbroken\n"
            + "1794669151\t0\t/x\t\n"
            + "1794669558\t2\t/tmp\tname\twith tab\n"
        let s = RemoteTmuxSession.parse(out)
        #expect(s.map(\.name) == ["api", "ipad-1", "name\twith tab"])
        #expect(s[0] == RemoteTmuxSession(name: "api", activity: Date(timeIntervalSince1970: 1794668927),
                                          attached: 0, path: "/home/me/work"))
        #expect(s[1].attached == 1)
        #expect(RemoteTmuxSession.parse("").isEmpty)
    }

    @Test func displayPath() {
        #expect(session("a").displayPath == "~")
        var s = session("a")
        s.path = "/home/me/work/x"
        #expect(s.displayPath == "~/work/x")
        s.path = "/tmp/x"
        #expect(s.displayPath == "/tmp/x")
        s.path = "/home"
        #expect(s.displayPath == "/home")
    }

    @Test func host() {
        #expect(HostSessions.isHost("devbox"))
        #expect(HostSessions.isHost("devbox-lan"))
        #expect(HostSessions.isHost("devbox.tail1234.ts.net"))
        #expect(!HostSessions.isHost("otherbox"))
        #expect(!HostSessions.isHost(nil))
    }

    /// The tab's command must read as a tab connected by hand, so it gets Reconnect and is known as that session.
    @Test func attachCommandIsARemoteTmuxTab() {
        let ref = HostSessions.attachRef("ipad-1", on: testHost)
        let parsed = RemoteSessionRef.from(sshArguments: ref.arguments)
        #expect(parsed == ref)
        #expect(ref.host == "devbox")
        #expect(ref.session == "ipad-1")
        #expect(TabRecovery.make(agent: nil, tmux: nil, remote: ref) { _ in false } == .reconnect(ref))
        #expect(ref.command == "ssh devbox -t 'tmux new-session -A -s ipad-1 '\\''cd ~/work && claude --verbose'\\'''")
        // A name the remote shell would split is quoted.
        #expect(HostSessions.attachRef("a b", on: testHost).arguments.last?.hasPrefix("tmux new-session -A -s 'a b' ") == true)
    }

    /// A tab in tmux on the Mac has a shared name of its own; a host session comes first.
    @Test func localTmuxHasASharedName() {
        var tab = TerminalTab(autoTitle: "t", cwd: "/")
        tab.tmuxSession = TmuxSessionRef(session: "notes")
        #expect(HostSessions.sessions(of: tab, live: [:]) == ["mac:notes"])
        tab.remoteSession = HostSessions.attachRef("old", on: testHost)
        #expect(HostSessions.sessions(of: tab, live: [:]) == ["old", "mac:notes"])
        #expect(HostSessions.sessions(of: tab, live: [tab.id: HostSessions.attachRef("now", on: testHost)]).first == "now")
        tab.tmuxSession = TmuxSessionRef(session: "notes", socketArgs: ["-L", "work"])
        #expect(HostSessions.sessions(of: tab, live: [:]) == ["old"])
    }

    @Test func macSessionsAreListedUnderTheirSharedNames() {
        let s = HostSessions.parseMac("1794668927\t0\t/Users/p/work\tnotes\n")
        #expect(s.map(\.name) == ["mac:notes"])
        #expect(HostSessions.isOnMac("mac:notes") && !HostSessions.isOnMac("notes"))
        #expect(HostSessions.tmuxName("mac:notes") == "notes")
        #expect(HostSessions.tmuxName("notes") == "notes")
    }

    @Test func aTabIsNamedAfterItsSessionNotTheCommand() {
        var tab = TerminalTab(autoTitle: "ssh devbox -t", cwd: "/")
        #expect(tab.displayTitle == "ssh devbox -t")
        tab.remoteSession = HostSessions.attachRef("work", on: testHost)
        #expect(tab.displayTitle == "work")
        tab.autoTitle = "~ · ssh"
        #expect(tab.displayTitle == "work")
        tab.autoTitle = "work api" // one of your own launchers
        #expect(tab.displayTitle == "work")
        tab.autoTitle = "Fix the bug"
        #expect(tab.displayTitle == "Fix the bug")
        tab.customTitle = "Mine"
        #expect(tab.displayTitle == "Mine")
    }

    @Test func endedSessions() {
        let a = session("a"), b = session("b")
        #expect(HostSessions.ended(before: [a, b], now: [b]) == ["a"])
        #expect(HostSessions.ended(before: [a], now: [a, b]).isEmpty)
        // The host restarted: its tabs keep what they can bring back.
        #expect(HostSessions.ended(before: [a, b], now: []).isEmpty)
    }

    @Test func killArgumentsNameOneExactSession() {
        let args = HostSessions.killArguments("it's", on: testHost, controlPath: "/c/%C")
        #expect(args.contains("BatchMode=yes"))
        #expect(args.dropLast().last == "devbox")
        #expect(args.last == TmuxKill.command(session: "it's") + #"; ! tmux has-session -t '=it'\''s' 2>/dev/null"#)
    }

    @Test func listArguments() {
        let args = HostSessions.listArguments(on: testHost, controlPath: "/c/%C")
        #expect(args.contains("BatchMode=yes"))
        #expect(args.contains("ConnectTimeout=5"))
        #expect(args.contains("ControlPath=/c/%C"))
        #expect(args.suffix(2) == ["devbox", "tmux list-sessions -F '\(RemoteTmuxSession.format)' || exit; " + HostSessions.namedClaudes])
    }
}
