import Foundation
import Testing
@testable import SmartTerminalCore

@Suite struct LocalSettingsTests {
    private func load(_ json: String) throws -> LocalSettings? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(json.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try LocalSettings.load(from: url)
    }

    @Test func noFileIsNoHost() throws {
        #expect(try LocalSettings.load(from: URL(fileURLWithPath: "/nowhere/settings.json")) == nil)
        #expect(try load("{}") == LocalSettings())
        #expect(LocalSettings().host == nil)
    }

    @Test func readsTheFile() throws {
        let s = try load(#"{"host":{"address":" devbox ","user":"me","folder":"","aliases":["devbox-lan"]},"launchers":["work"]}"#)
        #expect(s == LocalSettings(host: RemoteHost(address: "devbox", user: "me", aliases: ["devbox-lan"]), launchers: ["work"]))
        #expect(s?.host?.destination == "me@devbox")
    }

    @Test func aBrokenFileIsAnError() {
        for bad in ["{", #"{"host":{}}"#, #"{"host":{"address":"-oProxyCommand=x"}}"#, #"{"host":{"address":"a b"}}"#,
                    #"{"host":{"address":"a","user":"-x"}}"#] {
            #expect(throws: (any Error).self, "\(bad)") { try load(bad) }
        }
    }

    @Test func matching() {
        let full = RemoteHost(address: "devbox.example.com")
        #expect(full.matches("devbox") && full.matches("DevBox.example.com") && full.name == "devbox")
        #expect(!full.matches("devbox.example.org") && !full.matches("") && !full.matches(nil))
        let ip = RemoteHost(address: "10.0.0.5")
        #expect(ip.matches("10.0.0.5") && !ip.matches("10.0.0.6") && !ip.matches("10"))
        #expect(ip.name == "10.0.0.5" && ip.destination == "10.0.0.5")
    }

    @Test func whatANewSessionRuns() {
        func last(_ folder: String?, _ command: String?) -> String? {
            let h = RemoteHost(address: "devbox", user: "me", folder: folder, command: command)
            let ref = HostSessions.attachRef("s", on: h)
            #expect(ref.host == "devbox" && ref.session == "s" && RemoteSessionRef.from(sshArguments: ref.arguments) == ref)
            #expect(ref.arguments[1] == "me@devbox")
            return ref.arguments.last
        }
        #expect(last(nil, nil) == "tmux new-session -A -s s")
        #expect(last("~/my work", nil) == "tmux new-session -A -s s -c ~/'my work'")
        #expect(last(nil, "htop") == "tmux new-session -A -s s 'htop'")
        #expect(last("~", "claude") == "tmux new-session -A -s s 'cd ~ && claude'")
    }
}
