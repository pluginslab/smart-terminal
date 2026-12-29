import SwiftUI
import SmartTerminalCore

/// The remote host. Saved with a button: a half-typed address would be polled, and shared.
struct HostPane: View {
    let model: AppModel
    @State private var draft = RemoteHost(address: "")
    @State private var aliases = ""
    @State private var launchers = ""

    var body: some View {
        Form {
            Section {
                TextField("Address", text: $draft.address, prompt: Text("server.example.com"))
                TextField("User name", text: $draft.user.orEmpty, prompt: Text("as in your ssh configuration"))
                TextField("Other names", text: $aliases, prompt: Text("server-lan, 10.0.0.5"))
            } footer: {
                Text("Its tmux sessions are listed beside this Mac’s. Needs an SSH key that works without a prompt. Other names are ones your own ssh commands use for the same machine. The iPhone and iPad apps get the address over iCloud.")
            }
            Section {
                TextField("Folder", text: $draft.folder.orEmpty, prompt: Text("~"))
                TextField("Command", text: $draft.command.orEmpty, prompt: Text("the login shell"))
            } header: { Text("When a session has to be made again") } footer: {
                Text("{name} stands for the session’s name.")
            }
            Section {
                TextField("Your own commands", text: $launchers, prompt: Text("work, box"))
            } footer: {
                Text("Commands or shell functions of yours that connect to a tmux session. Their tabs are called after the session.")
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
        h.folder = h.folder?.trimmingCharacters(in: .whitespaces).nonEmpty
        h.command = h.command?.trimmingCharacters(in: .whitespaces).nonEmpty
        h.aliases = aliases.words
        return h.address.isEmpty ? nil : h
    }
    private var valid: Bool { edited?.isValid ?? true }
    private var changed: Bool { edited != model.settings.host || launchers.words != model.settings.launchers }

    private func load() {
        draft = model.settings.host ?? RemoteHost(address: "")
        aliases = draft.aliases.joined(separator: ", ")
        launchers = model.settings.launchers.joined(separator: ", ")
    }

    private func save() {
        model.changeSettings { $0.host = edited; $0.launchers = launchers.words }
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
                TextField("Command", text: $template.command, prompt: Text("just the shell"))
                Toggle("In a login shell", isOn: $template.loginShell)
                TextField("Set variables", text: $variables, prompt: Text("NAME=value, one per line"), axis: .vertical).lineLimit(1...8)
                TextField("Remove variables", text: $unset, prompt: Text("NAME, OTHER"), axis: .vertical).lineLimit(1...4)
            } footer: {
                Text("{name} stands for the session’s name. Variables are saved as plain text in settings.json: don’t put secrets there.")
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

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
    /// "a, b c" → ["a", "b", "c"]
    var words: [String] { split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init) }
}

private extension Binding where Value == String? {
    var orEmpty: Binding<String> { Binding<String>(get: { wrappedValue ?? "" }, set: { wrappedValue = $0.isEmpty ? nil : $0 }) }
}
