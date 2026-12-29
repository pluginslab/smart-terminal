import Foundation

extension ClaudeOptions {
    /// The conversation's room on current models, and where it is summarized: what
    /// Settings draws. `estimate`: Claude Code picks the point itself.
    public var room: (window: Int, compactsAt: Int?, estimate: Bool) {
        let window = context == .k200 ? 200_000 : 1_000_000
        switch compact {
        case .automatic: return (window, min(400_000, window), true)
        case .at: return (window, Self.tokens(compactAt).map { min($0, window) }, false)
        case .never: return (window, nil, false)
        }
    }

    /// 200000 → "200k", 1000000 → "1M"
    public static func short(_ tokens: Int) -> String {
        if tokens >= 1_000_000, tokens % 100_000 == 0 {
            return tokens % 1_000_000 == 0 ? "\(tokens / 1_000_000)M" : "\(tokens / 1_000_000).\(tokens % 1_000_000 / 100_000)M"
        }
        return "\(tokens / 1000)k"
    }
}

extension LaunchTemplate {
    /// What the template does, in plain sentences.
    public func summary(host: String?) -> String {
        let place = self.place == .mac ? "this Mac" : host ?? "the remote host"
        let where_: String
        switch folder {
        case .current: where_ = self.place == .mac ? "in the current tab’s folder" : "in the home folder"
        case .home: where_ = "in the home folder"
        case .fixed: where_ = path.isEmpty ? "in the home folder" : "in " + path
        case .ask: where_ = "in a folder it asks for"
        }
        let what: String
        if let claude {
            what = "Starts Claude Code"
        } else {
            let c = command.trimmingCharacters(in: .whitespacesAndNewlines)
            what = c.isEmpty ? "Opens a shell" : "Runs “\(c)”"
        }
        var by = ""
        if let claude {
            let account = switch claude.account {
            case .machine: ""
            case .subscription: "your Claude subscription"
            case .vertex: "Google Vertex AI"
            }
            by = claude.model.isEmpty ? account.isEmpty ? "" : ", using " + account
                : ", using \(claude.model)" + (account.isEmpty ? "" : " on " + account)
        }
        var all = ["\(what) on \(place), \(where_)\(by)."]
        all.append(tmux ? "It keeps running when you disconnect." : "It ends when you close the tab.")
        if let claude {
            let room = claude.room
            if let at = room.compactsAt {
                all.append("The conversation is summarized at \(room.estimate ? "about " : "")\(ClaudeOptions.short(at)) tokens.")
            } else if claude.compact == .never {
                all.append("The conversation is never summarized by itself.")
            }
        }
        return all.joined(separator: " ")
    }

    /// Why it couldn't start as it is set now, for Settings; nil when all is well.
    public func problem(host: RemoteHost?, home: String) -> String? {
        var t = self
        t.blockedFolders = [] // depends on where you are
        do { _ = try t.launch(name: "name", folder: home, host: host, home: home, tab: id); return nil } catch { return error.localizedDescription }
    }
}
