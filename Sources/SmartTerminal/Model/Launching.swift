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
                                             folder: asksFolder ? (template.place == .mac ? front : "~") : nil) else { return }
            name = answer.name
            if asksFolder { folder = answer.folder }
        }
        let id = UUID()
        do {
            let l = try template.launch(name: name, folder: folder, host: settings.host, home: TerminalSession.homeDirectory, tab: id)
            if let s = l.session, tab(showing: s) != nil || runningSessions.contains(where: { $0.name == s }) {
                return openSession(s, in: windowID)
            }
            var tab = TerminalTab(id: id, autoTitle: l.session.map(HostSessions.tmuxName) ?? template.name, cwd: l.cwd ?? TerminalSession.homeDirectory)
            tab.remoteSession = l.remote
            if let s = l.session, HostSessions.isOnMac(s) { tab.tmuxSession = TmuxSessionRef(session: HostSessions.tmuxName(s)) }
            let group = groupID.flatMap(group)
            mutate {
                $0.update(windowID) { $0.addTab(tab, nextToActive: false) }
                if let group { $0.place(tab: id, in: group, select: true) }
            }
            if !l.command.isEmpty { run(l.command, in: id, cwd: tab.cwd) }
        } catch { Confirm.cantStart(template, error) }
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

    func showSettings(_ pane: SettingsView.Pane) {
        settingsPane = pane
        (NSApp.delegate as? AppDelegate)?.showSettings(nil)
    }
}
