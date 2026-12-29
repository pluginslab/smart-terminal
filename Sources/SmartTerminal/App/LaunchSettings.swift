import SwiftUI
import SmartTerminalCore

// MARK: - Remote host

/// Saved with a button: a half-typed address would be polled, and shared.
struct HostPage: View {
    let model: AppModel
    @State private var address = ""
    @State private var user = ""
    @State private var aliases = ""

    var body: some View {
        SettingsPage(title: "Remote Host",
                     about: "One other computer you reach over SSH. Its running sessions are listed beside this Mac’s, and templates can start new ones there.") {
            Form {
                if let host = model.settings.host { Section { status(host) } }
                Section("Connection") {
                    SettingRow("Address", "Its name, a name from your SSH configuration, or an IP address.") {
                        SettingField(text: $address, example: "server.example.com")
                    }
                    SettingRow("User name", "Who you log in as there. Empty: as your SSH configuration says.") {
                        SettingField(text: $user, example: "me")
                    }
                }
                Section("When it can’t be reached") {
                    SettingRow("Other addresses", "Tried in order while the address above doesn’t answer, for example its address at home when your VPN is off. Only the same computer is accepted: its SSH key has to match.") {
                        SettingField(text: $aliases, example: "server-lan, 10.0.0.5")
                    }
                }
                Section {
                    HStack {
                        if model.settings.host != nil {
                            Button("Remove Host", role: .destructive) { model.changeSettings { $0.host = nil }; load() }
                        }
                        Spacer()
                        Button("Revert") { load() }.disabled(!changed)
                        Button("Save") { model.changeSettings { $0.host = edited }; load() }
                            .keyboardShortcut(.defaultAction).disabled(!valid || !changed)
                    }
                } footer: {
                    Text("Signing in needs an SSH key that works without a prompt. Your iPhone and iPad get the address over iCloud.")
                }
            }
            .formStyle(.grouped)
        }
        .onAppear(perform: load)
    }

    @ViewBuilder private func status(_ host: RemoteHost) -> some View {
        let n = model.host.sessions.count
        HStack(spacing: 8) {
            Circle().fill(model.host.unreachable ? .red : .green).frame(width: 9, height: 9)
            Text(model.host.unreachable ? "\(host.name) doesn’t answer"
                 : "\(host.name) · " + (n == 1 ? "1 session" : "\(n) sessions") + (model.host.route.map { " · by \($0)" } ?? ""))
            Spacer()
            Button("Check Now") { model.host.refresh(force: true) }
        }
    }

    private var edited: RemoteHost? {
        let a = address.trimmingCharacters(in: .whitespaces)
        return a.isEmpty ? nil : RemoteHost(address: a, user: user.trimmingCharacters(in: .whitespaces).nonEmpty, aliases: aliases.words)
    }
    private var valid: Bool { edited?.isValid ?? true }
    private var changed: Bool { edited != model.settings.host }

    private func load() {
        let h = model.settings.host
        address = h?.address ?? ""; user = h?.user ?? ""; aliases = h?.aliases.joined(separator: ", ") ?? ""
    }
}

// MARK: - A template

enum TemplateTab: String, CaseIterable { case session = "Session", claude = "Claude", advanced = "Advanced" }

/// One entry of the + menu. Changes are kept as they are made.
struct TemplatePage: View {
    @Bindable var model: AppModel
    @Binding var template: LaunchTemplate

    private var host: RemoteHost? { model.settings.host }
    private var tabs: [TemplateTab] { template.claude == nil ? [.session, .advanced] : TemplateTab.allCases }
    private var tab: TemplateTab { tabs.contains(model.templateTab) ? model.templateTab : .session }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: template.symbol).font(.title2).foregroundStyle(template.color?.color ?? .secondary)
                        .frame(width: 28)
                    Text(template.name.isEmpty ? "Unnamed" : template.name).font(.title2.weight(.semibold))
                }
                Text(template.summary(host: host?.name)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let problem = template.problem(host: host, home: TerminalSession.homeDirectory) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Picker("Page", selection: Binding(get: { tab }, set: { model.templateTab = $0 })) {
                    ForEach(tabs, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 4)
            switch tab {
            case .session: SessionTab(template: $template, hostName: host?.name)
            case .claude: if let claude = Binding($template.claude) { ClaudeTab(options: claude) }
            case .advanced: AdvancedTab(template: $template, host: host)
            }
        }
    }
}

/// Where it runs and what.
private struct SessionTab: View {
    @Binding var template: LaunchTemplate
    let hostName: String?
    /// Switching away from Claude and back keeps the choices made.
    @State private var lastClaude = ClaudeOptions()

    private static let symbols = ["terminal", "asterisk", "server.rack", "laptopcomputer", "cloud", "sparkles", "bolt",
                                  "hammer", "folder", "globe", "ladybug", "chart.bar"]

    private enum What: Hashable { case claude, command }
    private var what: Binding<What> {
        Binding(get: { template.claude != nil ? .claude : .command }, set: { new in
            if let c = template.claude { lastClaude = c }
            template.claude = new == .claude ? lastClaude : nil
        })
    }

    var body: some View {
        Form {
            Section("What it runs") {
                SettingRow("Program", template.claude == nil ? "A shell, or a command of yours in one." : "Its model, memory and account are on the Claude page.") {
                    Picker("", selection: what) {
                        Text("Claude Code").tag(What.claude)
                        Text("Shell or command").tag(What.command)
                    }.fixedSize()
                }
                if template.claude == nil {
                    SettingRow("Command", "Leave it empty for just a shell. {name} becomes the session’s name.") {
                        SettingField(text: $template.command, example: "npm run dev")
                    }
                }
            }
            Section("Where it runs") {
                SettingRow("Computer", hostName == nil && template.place == .host ? "No remote host is set up yet: see Remote Host." : "") {
                    Picker("", selection: $template.place) {
                        Text("This Mac").tag(LaunchTemplate.Place.mac)
                        Text(hostName ?? "Remote host").tag(LaunchTemplate.Place.host)
                    }.fixedSize()
                }
                SettingRow("Folder", folderHelp) {
                    Picker("", selection: $template.folder) {
                        if template.place == .mac { Text("The current tab’s").tag(LaunchTemplate.Folder.current) }
                        Text("Home").tag(LaunchTemplate.Folder.home)
                        Text("A set folder").tag(LaunchTemplate.Folder.fixed)
                        Text("Ask each time").tag(LaunchTemplate.Folder.ask)
                    }.fixedSize()
                }
                if template.folder == .fixed {
                    SettingRow("Path", "With {name} in it, each session gets a folder of its own, made when needed."
                               + (template.place == .host ? " Type it as it is on \(hostName ?? "the host")." : "")) {
                        HStack(spacing: 8) {
                            SettingField(text: $template.path, example: "~/work/{name}")
                            // The panel can only show this Mac's folders.
                            if template.place == .mac {
                                Button("Choose…") {
                                    FolderPanel.choose(from: template.path, on: NSApp.keyWindow) {
                                        template.path = LaunchTemplate.path(template.path, movedTo: $0)
                                    }
                                }
                                .fixedSize()
                            }
                        }
                    }
                }
            }
            Section("Keeping it running") {
                SettingRow("Keep running in the background", "Uses tmux: the session goes on when you disconnect, quit the app or lose the connection, and your iPhone and iPad can open it. Off: it ends with its tab.") {
                    Toggle("", isOn: $template.tmux).toggleStyle(.switch)
                }
                if template.tmux {
                    SettingRow("Session name", "Picking a name that is already running opens that session.") {
                        Picker("", selection: $template.sessionName) {
                            Text("Ask each time").tag(LaunchTemplate.SessionName.ask)
                            Text("The folder’s name").tag(LaunchTemplate.SessionName.folder)
                            Text("Always the same").tag(LaunchTemplate.SessionName.fixed)
                        }.fixedSize()
                    }
                    if template.sessionName == .fixed {
                        SettingRow("Name") { SettingField(text: $template.fixedName, example: "main") }
                    }
                }
            }
            Section("In the + menu") {
                SettingRow("Name") { SettingField(text: $template.name, example: "Name") }
                SettingRow("Icon and color") {
                    HStack {
                        Picker("", selection: $template.symbol) {
                            ForEach(Self.symbols + (Self.symbols.contains(template.symbol) ? [] : [template.symbol]), id: \.self) { s in
                                Image(systemName: s).tag(s)
                            }
                        }.fixedSize()
                        Picker("", selection: $template.color) {
                            Text("No color").tag(GroupColor?.none)
                            ForEach(GroupColor.allCases, id: \.self) { Text($0.displayName).tag(GroupColor?.some($0)) }
                        }.fixedSize()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: template.place) { _, p in if p == .host, template.folder == .current { template.folder = .home } }
    }

    private var folderHelp: String {
        switch template.folder {
        case .current: "Where the tab in front is when you click +."
        case .home: ""
        case .fixed: "Always the one below."
        case .ask: "A question before it starts."
        }
    }
}

/// How Claude Code runs.
private struct ClaudeTab: View {
    @Binding var options: ClaudeOptions
    @State private var otherModel = false

    private static let models = ["opus", "sonnet", "haiku", "fable"]
    private var modelChoice: Binding<String> {
        Binding(get: { otherModel || !(options.model.isEmpty || Self.models.contains(options.model)) ? "other" : options.model },
                set: { otherModel = $0 == "other"; if $0 != "other" { options.model = $0 } })
    }

    var body: some View {
        Form {
            Section("Model") {
                SettingRow("Model", "The short names always mean the newest one.") {
                    Picker("", selection: modelChoice) {
                        Text("Default").tag("")
                        ForEach(Self.models, id: \.self) { Text($0.capitalized).tag($0) }
                        Divider()
                        Text("A certain version").tag("other")
                    }.fixedSize()
                }
                if modelChoice.wrappedValue == "other" {
                    SettingRow("Full name") { SettingField(text: $options.model, example: "claude-opus-5-6") }
                }
                SettingRow("Effort", "How long it thinks. More is slower and uses more of your limits.") {
                    Picker("", selection: $options.effort) {
                        Text("Default").tag("")
                        Text("Low").tag("low"); Text("Medium").tag("medium"); Text("High").tag("high")
                        Text("Extra high").tag("xhigh"); Text("Maximum").tag("max")
                    }.fixedSize()
                }
            }
            Section {
                RoomBar(options: options)
                SettingRow("Context window", "The most the conversation can hold. Full is 1M tokens on current models.") {
                    Picker("", selection: $options.context) {
                        Text("Full").tag(ClaudeOptions.Context.standard)
                        Text("200k").tag(ClaudeOptions.Context.k200)
                    }.fixedSize()
                }
                SettingRow("Summarize older messages", "Makes room by replacing the conversation so far with a summary (“compacting”). Earlier costs less per message; later remembers more detail.") {
                    Picker("", selection: $options.compact) {
                        Text("Automatic").tag(ClaudeOptions.Compact.automatic)
                        Text("At a set size").tag(ClaudeOptions.Compact.at)
                        Text("Never").tag(ClaudeOptions.Compact.never)
                    }.fixedSize()
                }
                if options.compact == .at {
                    SettingRow("Size", ClaudeOptions.tokens(options.compactAt) == nil ? "Write 200k or 1M; 100k is the smallest." : "In tokens, 100k or more.") {
                        SettingField(text: $options.compactAt, example: "200k", width: 90)
                    }
                }
                SettingRow("Remember between messages for", "The prompt cache. After a longer break the whole conversation is read, and paid for, again. One hour costs a little more to store.") {
                    Picker("", selection: $options.cache) {
                        Text("Default").tag("")
                        Text("5 minutes").tag("5m")
                        Text("1 hour").tag("1h")
                    }.fixedSize()
                }
            } header: { Text("Memory") }
            Section("Account") {
                SettingRow("Runs on", accountHelp) {
                    Picker("", selection: $options.account) {
                        Text("Whatever is set up there").tag(ClaudeOptions.Account.machine)
                        Text("Claude subscription").tag(ClaudeOptions.Account.subscription)
                        Text("Google Vertex AI").tag(ClaudeOptions.Account.vertex)
                    }.fixedSize()
                }
                if options.account == .vertex {
                    SettingRow("Google Cloud project") { SettingField(text: $options.vertexProject, example: "my-project") }
                    SettingRow("Region") { SettingField(text: $options.vertexRegion, example: "eu", width: 130) }
                    SettingRow("Key file", "A service account’s key on that computer. Empty, or not there: your Google login on it.") {
                        SettingField(text: $options.vertexKey, example: "optional")
                    }
                }
            }
            Section("Permissions") {
                SettingRow("Never ask before acting", "Claude edits files and runs commands without asking you first. Only for places where a mistake is easy to undo.") {
                    Toggle("", isOn: $options.skipPermissions).toggleStyle(.switch)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var accountHelp: String {
        switch options.account {
        case .machine: "Uses the account Claude Code has on that computer."
        case .subscription: "Your Pro or Max plan, also where something else is set up."
        case .vertex: "Billed to your Google Cloud project."
        }
    }
}

/// The context window as a bar: what is used before the conversation is summarized.
private struct RoomBar: View {
    let options: ClaudeOptions

    var body: some View {
        let room = options.room
        let full = 1_000_000.0
        let used = Double(room.compactsAt ?? room.window)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    Capsule().fill(Color.secondary.opacity(0.22)).frame(width: g.size.width * Double(room.window) / full)
                    Capsule().fill(Color.accentColor).frame(width: g.size.width * used / full)
                }
            }
            .frame(height: 12)
            Text(caption(room)).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption(room))
    }

    private func caption(_ room: (window: Int, compactsAt: Int?, estimate: Bool)) -> String {
        let window = ClaudeOptions.short(room.window)
        guard let at = room.compactsAt else {
            return options.compact == .never ? "Up to \(window), then the conversation stops until you compact it yourself." : "Up to \(window)."
        }
        let point = ClaudeOptions.short(at)
        if room.estimate { return "Summarized at about \(point) of \(window), unless Claude Code’s own settings there say otherwise." }
        return at < room.window ? "Summarized at \(point). The rest of the \(window) window isn’t used." : "Uses the whole \(window) window, then summarizes."
    }
}

/// What few templates need.
private struct AdvancedTab: View {
    @Binding var template: LaunchTemplate
    let host: RemoteHost?
    // Typed as text; kept here so a comma or line being typed isn't tidied away.
    @State private var variables = ""
    @State private var unset = ""
    @State private var forwards = ""
    @State private var blocked = ""
    @State private var showCommand = false

    var body: some View {
        Form {
            Section("Safety") {
                SettingRow("Never start in", "Folders, and everything in them, where this template refuses to start.") {
                    SettingField(text: $blocked, example: "~/client, ~/private")
                }
                SettingRow("Check first", "A command that should succeed before the start. If it fails you get the warning, and it starts anyway.") {
                    SettingField(text: $template.check, example: "vpn status")
                }
                if !template.check.isEmpty {
                    SettingRow("Warning") { SettingField(text: $template.warning, example: "The VPN is off.") }
                }
            }
            Section("Environment") {
                SettingRow("Set variables", "One per line. Saved as plain text: no passwords or keys.") {
                    SettingField(text: $variables, example: "NAME=value", width: 340, lines: 8)
                }
                SettingRow("Remove variables", "Ones the computer sets that this session shouldn’t have.") {
                    SettingField(text: $unset, example: "NAME, OTHER", width: 340, lines: 4)
                }
                SettingRow("Use a login shell", "Turn on if a program isn’t found that works in your own terminal.") {
                    Toggle("", isOn: $template.loginShell).toggleStyle(.switch)
                }
            }
            if template.place == .host {
                Section("Network") {
                    SettingRow("Open ports on this Mac", "Leads each to the same port on \(host?.name ?? "the host"), so a page or login served there opens in your browser here.") {
                        SettingField(text: $forwards, example: "3000, 8080")
                    }
                }
            }
            if let claude = Binding($template.claude) {
                Section("Claude Code") {
                    SettingRow("Extra arguments", "Added to the claude command as they are.") {
                        SettingField(text: claude.arguments, example: "--add-dir ~/shared")
                    }
                }
            }
            Section {
                DisclosureGroup("The command it types", isExpanded: $showCommand) {
                    Text(command).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            variables = template.set.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
            unset = template.unset.joined(separator: ", ")
            forwards = template.forwards.joined(separator: ", ")
            blocked = template.blockedFolders.joined(separator: ", ")
        }
        .onChange(of: variables) { _, v in
            let pairs = v.split(separator: "\n").compactMap { line -> (String, String)? in
                guard let eq = line.firstIndex(of: "=") else { return nil }
                return (line[..<eq].trimmingCharacters(in: .whitespaces), String(line[line.index(after: eq)...]))
            }
            template.set = Dictionary(pairs.filter { !$0.0.isEmpty }, uniquingKeysWith: { $1 })
        }
        .onChange(of: unset) { _, v in template.unset = v.words }
        .onChange(of: forwards) { _, v in template.forwards = v.words }
        .onChange(of: blocked) { _, v in
            // Folder names may hold spaces: only commas and line ends part them.
            template.blockedFolders = v.split(whereSeparator: { $0 == "," || $0.isNewline })
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }

    private var command: String {
        var t = template
        t.blockedFolders = []
        let c = (try? t.launch(name: "name", folder: TerminalSession.homeDirectory, host: host, home: TerminalSession.homeDirectory, tab: t.id))?.command
        return c.map { $0.isEmpty ? "Nothing: just the shell." : $0 } ?? "Not complete yet."
    }
}
