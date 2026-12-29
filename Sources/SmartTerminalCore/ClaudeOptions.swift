import Foundation

/// How a template starts Claude Code. Each choice becomes a flag or an environment
/// variable Claude Code documents (code.claude.com/docs: model-config, env-vars).
public struct ClaudeOptions: Codable, Equatable, Sendable {
    /// Who answers and is billed. `machine`: however Claude Code is set up there.
    public enum Account: String, Codable, CaseIterable, Sendable { case machine, subscription, vertex }
    /// `standard`: the model's own (1M on current models).
    public enum Context: String, Codable, CaseIterable, Sendable { case standard, k200 }
    public enum Compact: String, Codable, CaseIterable, Sendable { case automatic, at, never }

    /// An alias ("opus") or a full name; empty is the default model.
    public var model = ""
    public var effort = ""
    public var context = Context.standard
    public var compact = Compact.automatic
    /// For `Compact.at`: tokens, "200k" or "1M".
    public var compactAt = "200k"
    /// How long the prompt cache lives, "5m" or "1h"; empty leaves it to Claude Code.
    public var cache = ""
    public var skipPermissions = false
    public var account = Account.machine
    public var vertexProject = ""
    public var vertexRegion = ""
    /// A service account's key file there, used when it can be read; else the Google login.
    public var vertexKey = ""
    /// More arguments, as typed.
    public var arguments = ""

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T { try c.decodeIfPresent(T.self, forKey: key) ?? fallback }
        model = try get(.model, model); effort = try get(.effort, effort); context = try get(.context, context)
        compact = try get(.compact, compact); compactAt = try get(.compactAt, compactAt); cache = try get(.cache, cache)
        skipPermissions = try get(.skipPermissions, skipPermissions); account = try get(.account, account)
        vertexProject = try get(.vertexProject, vertexProject); vertexRegion = try get(.vertexRegion, vertexRegion)
        vertexKey = try get(.vertexKey, vertexKey); arguments = try get(.arguments, arguments)
    }

    /// "200k", "200000", "1M"; a bare 100 to 1000 means thousands, as for /autocompact.
    /// Nil when it isn't a size, or under the 100k Claude Code accepts.
    public static func tokens(_ text: String) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        let unit = t.hasSuffix("k") ? 1000 : t.hasSuffix("m") ? 1_000_000 : 1
        guard var n = Int(unit == 1 ? t : String(t.dropLast())), n > 0, n <= 10_000_000 else { return nil }
        n *= unit == 1 && (100...1000).contains(n) ? 1000 : unit
        return n >= 100_000 ? n : nil
    }

    /// What decides the account and the sizes above. Cleared first when the template picks
    /// the account: the shell or the tmux server there may still hold another setup's.
    static let managed = ["ANTHROPIC_BASE_URL", "ANTHROPIC_DEFAULT_HAIKU_MODEL", "ANTHROPIC_DEFAULT_OPUS_MODEL",
                          "ANTHROPIC_DEFAULT_SONNET_MODEL", "ANTHROPIC_MODEL", "ANTHROPIC_VERTEX_PROJECT_ID",
                          "CLAUDE_CODE_AUTO_COMPACT_WINDOW", "CLAUDE_CODE_DISABLE_1M_CONTEXT", "CLAUDE_CODE_PROMPT_CACHE_TTL",
                          "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLOUD_ML_REGION", "DISABLE_AUTO_COMPACT"]

    /// Shell lines that set Claude Code's environment.
    func environment() throws -> [String] {
        var set: [(String, String)] = []
        if context == .k200 { set.append(("CLAUDE_CODE_DISABLE_1M_CONTEXT", "1")) }
        switch compact {
        case .automatic: break
        case .at:
            guard let n = Self.tokens(compactAt) else { throw LaunchTemplate.Problem.badCompact(compactAt) }
            set.append(("CLAUDE_CODE_AUTO_COMPACT_WINDOW", String(n)))
        case .never: set.append(("DISABLE_AUTO_COMPACT", "1"))
        }
        if !cache.isEmpty { set.append(("CLAUDE_CODE_PROMPT_CACHE_TTL", cache)) }
        if account == .vertex {
            guard !vertexProject.isEmpty, !vertexRegion.isEmpty else { throw LaunchTemplate.Problem.noVertexProject }
            set += [("CLAUDE_CODE_USE_VERTEX", "1"), ("ANTHROPIC_VERTEX_PROJECT_ID", vertexProject), ("CLOUD_ML_REGION", vertexRegion)]
        }
        // Where Claude Code's installer puts it, which not every shell has on its PATH.
        var lines = [#"export PATH="$HOME/.local/bin:$PATH""#]
        if account != .machine { lines.append("unset " + Self.managed.joined(separator: " ")) }
        if !set.isEmpty { lines.append("export " + set.map { "\($0.0)=\(AgentSessionRef.shellQuote($0.1))" }.joined(separator: " ")) }
        if account == .vertex, !vertexKey.isEmpty {
            let key = HostSessions.quotePath(vertexKey)
            lines.append("if [ -r \(key) ]; then GOOGLE_APPLICATION_CREDENTIALS=\(key); export GOOGLE_APPLICATION_CREDENTIALS; fi")
        }
        return lines
    }

    /// `command`: the program, never a shell function of the same name with its own ideas.
    var commandLine: String {
        var c = "command claude"
        if skipPermissions { c += " --dangerously-skip-permissions" }
        if !model.isEmpty { c += " --model " + AgentSessionRef.shellQuote(model) }
        if !effort.isEmpty { c += " --effort " + AgentSessionRef.shellQuote(effort) }
        let more = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        return more.isEmpty ? c : c + " " + more
    }

    /// The same for a tmux session, so that running it once more, after a reboot ended the
    /// session, goes on with its conversation. A hook given with this command notes the
    /// current conversation (also after /clear and /resume) in a file named for this start.
    func resumingCommandLine(start: UUID) -> String {
        let hook = #"{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"sed -nE 's/.*\"session_id\": *\"([0-9a-f-]+)\".*/\\1/p' > \"$SMART_TERMINAL_RECORD\""}]}]}}"#
        let claude = commandLine + " --settings " + TmuxKill.quote(hook)
        return #"r="$HOME/.local/state/smart-terminal/\#(start.uuidString)"; mkdir -p "${r%/*}"; export SMART_TERMINAL_RECORD="$r"; "#
            + #"c() { \#(claude) "$@"; }; "#
            // One that can't be resumed (nothing was ever typed) ends at once: start anew.
            + #"if [ -s "$r" ]; then t=$(date +%s); c --resume "$(cat "$r")" || [ $(($(date +%s) - t)) -gt 15 ] || c; else c; fi"#
    }
}
