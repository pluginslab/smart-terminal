import SwiftUI
import SmartTerminalCore

/// The remote host. Saved with a button: a half-typed address would be polled, and shared.
struct HostPane: View {
    let model: AppModel
    @State private var draft = RemoteHost(address: "")
    @State private var aliases = ""

    var body: some View {
        Form {
            Section {
                TextField("Address", text: $draft.address, prompt: Text("server.example.com"))
                TextField("User name", text: $draft.user.orEmpty, prompt: Text("as in your ssh configuration"))
                TextField("Other names", text: $aliases, prompt: Text("server-lan, 10.0.0.5"))
            } footer: {
                Text("Its tmux sessions are listed beside this Mac’s. Needs an SSH key that works without a prompt. Other names are ones your ssh configuration has for the same machine, such as its address at home: they are tried while the address doesn’t answer, and only a machine with the same host key is accepted. The iPhone and iPad apps get the address over iCloud.")
            }
            HStack {
                if model.settings.host != nil {
                    Button("Remove Host", role: .destructive) { model.changeSettings { $0.host = nil }; load() }
                }
                Spacer()
                Button("Save") { save() }.keyboardShortcut(.defaultAction).disabled(!valid || !changed)
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: load)
    }

    private var edited: RemoteHost? {
        var h = draft
        h.address = h.address.trimmingCharacters(in: .whitespaces)
        h.user = h.user?.trimmingCharacters(in: .whitespaces).nonEmpty
        h.aliases = aliases.words
        return h.address.isEmpty ? nil : h
    }
    private var valid: Bool { edited?.isValid ?? true }
    private var changed: Bool { edited != model.settings.host }

    private func load() {
        draft = model.settings.host ?? RemoteHost(address: "")
        aliases = draft.aliases.joined(separator: ", ")
    }

    private func save() {
        model.changeSettings { $0.host = edited }
        load()
    }
}

/// The + menu's entries.
struct TemplatesPane: View {
    let model: AppModel
    @State private var selected: UUID?

    private var templates: [LaunchTemplate] { model.settings.menu }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach(templates) { t in
                        Label {
                            Text(t.name.isEmpty ? "Unnamed" : t.name)
                        } icon: {
                            Image(systemName: t.symbol).foregroundStyle(t.color?.color ?? .secondary)
                        }
                        .tag(t.id)
                    }
                    .onMove { from, to in edit { $0.move(fromOffsets: from, toOffset: to) } }
                }
                Divider()
                HStack(spacing: 4) {
                    Button { add(LaunchTemplate(name: "New Template")) } label: { Image(systemName: "plus").frame(width: 20, height: 20) }
                        .help("Add a Template")
                    Button { remove() } label: { Image(systemName: "minus").frame(width: 20, height: 20) }
                        .help("Remove the Template").disabled(current == nil)
                    Button { duplicate() } label: { Image(systemName: "plus.square.on.square").frame(width: 20, height: 20) }
                        .help("Duplicate the Template").disabled(current == nil)
                    Spacer()
                }
                .buttonStyle(.borderless).padding(6)
            }
            .frame(width: 200)
            Divider()
            if let current {
                TemplateForm(template: Binding(get: { current }, set: { new in
                    edit { all in if let i = all.firstIndex(where: { $0.id == new.id }) { all[i] = new } }
                }), hostName: model.settings.host?.name)
                .id(current.id)
            } else {
                ContentUnavailableView("No Template Selected", systemImage: "plus",
                                       description: Text("These are the entries of the + menu."))
            }
        }
        .onAppear { if selected == nil { selected = templates.first?.id } }
    }

    private var current: LaunchTemplate? { templates.first { $0.id == selected } }

    private func edit(_ change: (inout [LaunchTemplate]) -> Void) {
        var all = templates
        change(&all)
        model.changeSettings { $0.templates = all }
    }
    private func add(_ t: LaunchTemplate) { edit { $0.append(t) }; selected = t.id }
    private func duplicate() {
        guard var t = current else { return }
        t.id = UUID()
        t.name += " copy"
        add(t)
    }
    private func remove() {
        guard let i = templates.firstIndex(where: { $0.id == selected }) else { return }
        edit { $0.remove(at: i) }
        selected = templates.indices.contains(i) ? templates[i].id : templates.last?.id
    }
}

private struct TemplateForm: View {
    @Binding var template: LaunchTemplate
    let hostName: String?
    // Lists are typed as text; kept here so a comma or line being typed isn't tidied away.
    @State private var variables = ""
    @State private var unset = ""
    @State private var forwards = ""
    @State private var blocked = ""

    private static let symbols = ["terminal", "asterisk", "server.rack", "laptopcomputer", "cloud", "sparkles", "bolt",
                                  "hammer", "folder", "globe", "ladybug", "chart.bar"]

    /// Switching away and back keeps the choices made.
    @State private var lastClaude = ClaudeOptions()
    private var runsClaude: Binding<Bool> {
        Binding(get: { template.claude != nil }, set: { on in
            if let c = template.claude { lastClaude = c }
            template.claude = on ? lastClaude : nil
        })
    }

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $template.name)
                Picker("Icon", selection: $template.symbol) {
                    ForEach(Self.symbols + (Self.symbols.contains(template.symbol) ? [] : [template.symbol]), id: \.self) { s in
                        Image(systemName: s).tag(s)
                    }
                }
                Picker("Color", selection: $template.color) {
                    Text("None").tag(GroupColor?.none)
                    ForEach(GroupColor.allCases, id: \.self) { Text($0.displayName).tag(GroupColor?.some($0)) }
                }
            }
            Section {
                Picker("Runs on", selection: $template.place) {
                    Text("This Mac").tag(LaunchTemplate.Place.mac)
                    Text(hostName ?? "Remote host (none set up)").tag(LaunchTemplate.Place.host)
                }
                Toggle("In a tmux session", isOn: $template.tmux)
                if template.tmux {
                    Picker("Session name", selection: $template.sessionName) {
                        Text("Ask").tag(LaunchTemplate.SessionName.ask)
                        Text("The folder’s name").tag(LaunchTemplate.SessionName.folder)
                        Text("Always the same").tag(LaunchTemplate.SessionName.fixed)
                    }
                    if template.sessionName == .fixed { TextField("Name of the session", text: $template.fixedName) }
                }
                Picker("Folder", selection: $template.folder) {
                    if template.place == .mac { Text("The current tab’s").tag(LaunchTemplate.Folder.current) }
                    Text("Home").tag(LaunchTemplate.Folder.home)
                    Text("Always the same").tag(LaunchTemplate.Folder.fixed)
                    Text("Ask").tag(LaunchTemplate.Folder.ask)
                }
                if template.folder == .fixed { TextField("Path", text: $template.path, prompt: Text("~/work/{name}")) }
            }
            Section {
                Picker("Runs", selection: runsClaude) {
                    Text("Claude Code").tag(true)
                    Text("A shell or command").tag(false)
                }
                if template.claude == nil {
                    TextField("Command", text: $template.command, prompt: Text("just the shell"))
                }
            }
            if let claude = Binding($template.claude) { ClaudeSections(options: claude) }
            Section {
                Toggle("In a login shell", isOn: $template.loginShell)
                TextField("Set variables", text: $variables, prompt: Text("NAME=value, one per line"), axis: .vertical).lineLimit(1...8)
                TextField("Remove variables", text: $unset, prompt: Text("NAME, OTHER"), axis: .vertical).lineLimit(1...4)
            } header: { Text("Environment") } footer: {
                Text("Variables are saved as plain text in settings.json: don’t put secrets there.")
            }
            Section {
                TextField("Check first", text: $template.check, prompt: Text("a command that should succeed"))
                if !template.check.isEmpty { TextField("Warning if it fails", text: $template.warning) }
                TextField("Never in these folders", text: $blocked, prompt: Text("~/client, ~/private"))
                if template.place == .host { TextField("Forward ports", text: $forwards, prompt: Text("3000, 8080:localhost:80")) }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            variables = template.set.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
            unset = template.unset.joined(separator: ", ")
            forwards = template.forwards.joined(separator: ", ")
            blocked = template.blockedFolders.joined(separator: ", ")
        }
        .onChange(of: template.place) { _, p in if p == .host, template.folder == .current { template.folder = .home } }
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
}

private struct ClaudeSections: View {
    @Binding var options: ClaudeOptions

    var body: some View {
        Section {
            TextField("Model", text: $options.model, prompt: Text("the default, or opus, sonnet, a full name"))
            Picker("Effort", selection: $options.effort) {
                Text("Default").tag("")
                ForEach(["low", "medium", "high", "xhigh", "max"], id: \.self) { Text($0).tag($0) }
            }
            Toggle("Skip permission prompts", isOn: $options.skipPermissions)
            TextField("More arguments", text: $options.arguments, prompt: Text("--add-dir ~/shared"))
        } header: { Text("Claude Code") }
        Section {
            Picker("Context window", selection: $options.context) {
                Text("The model’s full window (up to 1M)").tag(ClaudeOptions.Context.standard)
                Text("200k").tag(ClaudeOptions.Context.k200)
            }
            Picker("Compact automatically", selection: $options.compact) {
                Text("When Claude Code decides").tag(ClaudeOptions.Compact.automatic)
                Text("At a size").tag(ClaudeOptions.Compact.at)
                Text("Never").tag(ClaudeOptions.Compact.never)
            }
            if options.compact == .at {
                TextField("Compact at", text: $options.compactAt, prompt: Text("200k"))
                if ClaudeOptions.tokens(options.compactAt) == nil {
                    Text("Write 200k or 1M; 100k is the smallest.").font(.callout).foregroundStyle(.red)
                } else {
                    Text(options.context == .k200 ? "The conversation is summarized when it reaches this size, or 200k."
                         : "The conversation is summarized when it reaches this size: what the window holds beyond it isn’t used.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Picker("Prompt cache", selection: $options.cache) {
                Text("Default").tag("")
                Text("5 minutes").tag("5m")
                Text("1 hour").tag("1h")
            }
        } header: { Text("Context") } footer: {
            Text("Left to itself, Claude Code compacts near 400k tokens on models with a 1M window, and at 200k on a 200k window. A size above the window counts as the window. A 1-hour cache costs more to write, and saves reading a long conversation again after a break.")
        }
        Section {
            Picker("Account", selection: $options.account) {
                Text("As set up on the machine").tag(ClaudeOptions.Account.machine)
                Text("Claude subscription").tag(ClaudeOptions.Account.subscription)
                Text("Google Vertex AI").tag(ClaudeOptions.Account.vertex)
            }
            if options.account == .vertex {
                TextField("Project", text: $options.vertexProject)
                TextField("Region", text: $options.vertexRegion, prompt: Text("eu, us-east5, global"))
                TextField("Key file", text: $options.vertexKey, prompt: Text("optional; else the Google login there"))
            }
        } header: { Text("Account") } footer: {
            Text("Subscription and Vertex AI clear what the shell there has set for the other.")
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
    /// "a, b c" → ["a", "b", "c"]
    var words: [String] { split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init) }
}

private extension Binding where Value == String? {
    var orEmpty: Binding<String> { Binding<String>(get: { wrappedValue ?? "" }, set: { wrappedValue = $0.isEmpty ? nil : $0 }) }
}
