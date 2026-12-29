import AppKit
import SmartTerminalCore

/// The + menu: starting its templates, and changing the settings they are kept in.
extension AppModel {
    /// Starts a template in a new tab, in `group` or at the end of the window. Asks for
    /// what it leaves open. A session already running is shown as it is.
    func launch(_ template: LaunchTemplate, in windowID: UUID, group groupID: UUID?) {
        guard window(windowID) != nil else { return }
        let front = currentFolder(in: windowID, group: groupID)
        var name = "", folder: String? = front
        let asksName = template.tmux && template.sessionName == .ask, asksFolder = template.folder == .ask
        if asksName || asksFolder {
            guard let answer = Confirm.start(template, name: asksName ? "" : nil,
                                             folder: asksFolder ? (template.place == .mac ? front ?? "~" : "~") : nil) else { return }
            name = answer.name
            if asksFolder { folder = answer.folder }
        }
        let id = UUID()
        do {
            let l = try template.launch(name: name, folder: folder, host: settings.host, home: TerminalSession.homeDirectory, tab: id)
            if let s = l.session, tab(showing: s) != nil || runningSessions.contains(where: { $0.name == s }) {
                return openSession(s, in: windowID)
            }
            if let s = l.session { launches[s] = l; saveLaunches() }
            var tab = TerminalTab(id: id, autoTitle: l.session.map(HostSessions.tmuxName) ?? template.name, cwd: l.cwd ?? TerminalSession.homeDirectory)
            tab.remoteSession = l.remote
            if let s = l.session, HostSessions.isOnMac(s) { tab.tmuxSession = TmuxSessionRef(session: HostSessions.tmuxName(s)) }
            let group = groupID.flatMap(group)
            mutate {
                $0.update(windowID) { $0.addTab(tab, nextToActive: false) }
                if let group { $0.place(tab: id, in: group, select: true) }
            }
            if !l.command.isEmpty { run(l.command, remote: l.remote, in: id, cwd: tab.cwd) }
        } catch { Confirm.cantStart(template, error) }
    }

    // MARK: - Started sessions

    private var launchesURL: URL { supportDirectory.appendingPathComponent("launches.json") }
    private var typedFolder: URL { supportDirectory.appendingPathComponent("typed", isDirectory: true) }

    func loadLaunches() {
        try? FileManager.default.removeItem(at: typedFolder)
        launches = (try? Data(contentsOf: launchesURL)).flatMap { try? JSONDecoder().decode([String: LaunchTemplate.Launch].self, from: $0) } ?? [:]
    }

    private func saveLaunches() {
        try? FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(launches).write(to: launchesURL, options: .atomic)
    }

    func forgetLaunches(_ names: some Sequence<String>) {
        let known = names.filter { launches[$0] != nil }
        guard !known.isEmpty else { return }
        known.forEach { launches[$0] = nil }
        saveLaunches()
    }

    /// What to type for a command. A new shell isn't reading yet, and until it does the
    /// terminal keeps at most 1024 bytes of a line (MAX_CANON): a long command goes into
    /// a file, which the tab's shell reads as if it had been typed.
    func typed(_ command: String, tab: UUID) -> String {
        guard command.utf8.count > 900 else { return command }
        let file = typedFolder.appendingPathComponent(tab.uuidString)
        do {
            try FileManager.default.createDirectory(at: typedFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try (command + "\n").write(to: file, atomically: true, encoding: .utf8)
            return ". " + AgentSessionRef.shellQuote(file.path)
        } catch { return command }
    }

    /// Where a new tab would start: with the group's last tab, else the one in front.
    private func currentFolder(in windowID: UUID, group: UUID?) -> String? {
        let last = group.flatMap { g in layout.windowID(containingGroup: g).flatMap { window($0)?.tabs(in: g).last } }
        return (last ?? (group == nil ? window(windowID)?.activeTab : nil)).flatMap { sessions.currentDirectory(of: $0.id) ?? $0.cwd }
    }

    /// Takes on and saves changed settings.
    func changeSettings(_ change: (inout LocalSettings) -> Void) {
        var s = settings
        change(&s)
        guard s != settings else { return }
        let otherHost = s.host != settings.host
        settings = s
        LocalSettings.current = s
        do { try s.save(to: supportDirectory.appendingPathComponent("settings.json")) } catch {
            NSLog("settings.json can't be saved: %@", String(describing: error))
        }
        if otherHost {
            host.hostChanged()
            shareAddress()
        }
    }

    /// Nil shows the first template.
    func showSettings(_ pane: SettingsView.Pane? = nil) {
        settingsPane = pane ?? settings.menu.first.map { .template($0.id) } ?? .host
        (NSApp.delegate as? AppDelegate)?.showSettings(nil)
    }
}
