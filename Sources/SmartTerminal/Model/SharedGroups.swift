import AppKit
import Security
import SmartTerminalCore

extension DropTarget {
    /// The unopened session this is next to.
    var session: String? {
        switch self {
        case .beforeSession(let s), .afterSession(let s): s
        default: nil
        }
    }
}

/// The groups as every device sees them (iCloud), and the running sessions in them.
/// A row is a running tmux session, on the remote host or this Mac (or a tab with a plain
/// shell): connected or not it is the same row, and closing it ends the session.
/// The windows hold the tabs and their groups; `shared` also has the groups no tab is
/// in and the group of each session that isn't open. See GroupTracker for how a change
/// to the tabs gets into it, and AppLayout.apply for the way back.
extension AppModel {
    // MARK: - What the lists show

    /// A window's groups in the left column: its own, and those no window has a tab in.
    func displayedGroups(in windowID: UUID) -> [TabGroup] {
        guard let w = window(windowID) else { return [] }
        return shared.orderedGroups.compactMap { g in
            w.group(g.id) ?? (layout.windowID(containingGroup: g.id) == nil ? g : nil)
        }
    }

    func group(_ id: UUID) -> TabGroup? {
        layout.windowID(containingGroup: id).flatMap { window($0)?.group(id) }
            ?? shared.groups[id].map { TabGroup(id: id, name: $0.name, color: $0.color) }
    }

    /// The running tmux sessions, on the remote host and on this Mac.
    var runningSessions: [RemoteTmuxSession] { host.sessions + mac.sessions }

    /// Running sessions no tab is showing, that belong in this list.
    func unopenedSessions(in category: TabCategory, window windowID: UUID) -> [RemoteTmuxSession] {
        let open = Set(layout.windows.flatMap(\.tabs).flatMap { HostSessions.sessions(of: $0, live: liveRemote) })
        let here = Set(displayedGroups(in: windowID).map(\.id))
        return runningSessions.filter { s in
            guard !open.contains(s.name) else { return false }
            let g = shared.group(of: s.name)
            return switch category {
            case .all: g.map(here.contains) ?? true
            case .ungrouped: g == nil
            case .group(let id): g == id
            }
        }
    }

    // MARK: - Order

    /// A row of the session list: a tab, or a session no tab shows.
    enum SessionListRow: Identifiable {
        case tab(TerminalTab), unopened(RemoteTmuxSession)
        var id: String {
            switch self {
            case .tab(let t): t.id.uuidString
            case .unopened(let s): "session:" + s.name
            }
        }
        var tabID: UUID? { if case .tab(let t) = self { t.id } else { nil } }
    }

    /// The rows of a list in the order every device shows them.
    func rows(in category: TabCategory, window windowID: UUID) -> [SessionListRow] {
        let tabs = (window(windowID)?.tabs ?? []).filter(category.contains)
        let all = tabs.map(SessionListRow.tab) + unopenedSessions(in: category, window: windowID).map(SessionListRow.unopened)
        return shared.sorted(all, key: rowKey, group: category == .all ? { row in
            switch row {
            case .tab(let t): t.groupID
            case .unopened(let s): self.shared.group(of: s.name)
            }
        } : nil)
    }

    private func rowKey(_ row: SessionListRow) -> String {
        switch row {
        case .tab(let t): HostSessions.rowKey(of: t, live: liveRemote)
        case .unopened(let s): s.name
        }
    }

    /// After a drop next to a row: gives what was dropped that place in the shared order.
    func placeRow(of payload: DragPayload, at target: DropTarget) {
        func key(_ id: UUID) -> String? { layout.windowID(containingTab: id).flatMap { window($0)?.tab(id) }.map { HostSessions.rowKey(of: $0, live: liveRemote) } }
        let row: String? = switch payload {
        case .tab(let t): key(t)
        case .session(let s): s
        case .group: nil
        }
        let (other, before): (String?, Bool) = switch target {
        case .beforeTab(let t): (key(t), true)
        case .afterTab(let t): (key(t), false)
        case .beforeSession(let s): (s, true)
        case .afterSession(let s): (s, false)
        case .intoGroup, .beforeGroup, .afterGroup, .end: (nil, false)
        }
        guard let row, let other else { return }
        let every = layout.windows.flatMap(\.tabs).map { HostSessions.rowKey(of: $0, live: liveRemote) } + runningSessions.map(\.name)
        changeShared { $0.place(row, before: before, other, among: Array(Set(every))) }
        mutate { $0.arrangeTabs(by: shared, live: liveRemote) }
    }

    // MARK: - Sessions

    /// The tab (and its window) attached to, or reconnecting to, this session on the remote host.
    func tab(showing name: String) -> (UUID, UUID)? {
        for w in layout.windows {
            if let t = w.tabs.first(where: { HostSessions.sessions(of: $0, live: liveRemote).contains(name) }) {
                return (w.id, t.id)
            }
        }
        return nil
    }

    /// Shows a running session: the tab already on it, else a new tab in the
    /// session's group (or in none), through the same path as Reconnect after a restart
    /// (the tab is given the ssh reference and `resumeAgent` types it).
    func openSession(_ name: String, in windowID: UUID) {
        if let (wid, tabID) = tab(showing: name) {
            select(tabID)
            if wid != windowID { windows?.focusWindow(for: wid) }
            return
        }
        guard window(windowID) != nil, HostSessions.isOnMac(name) || HostSessions.host != nil else { return }
        var tab = TerminalTab(customTitle: closedTab(on: name)?.customTitle,
                              autoTitle: HostSessions.tmuxName(name), cwd: TerminalSession.homeDirectory)
        if HostSessions.isOnMac(name) {
            tab.tmuxSession = TmuxSessionRef(session: HostSessions.tmuxName(name))
        } else if let host = HostSessions.host {
            tab.remoteSession = launches[name]?.remote ?? HostSessions.attachRef(name, on: host)
        }
        let group = shared.group(of: name).flatMap(group)
        mutate {
            $0.update(windowID) { $0.addTab(tab, nextToActive: false) }
            if let group { $0.place(tab: tab.id, in: group, select: true) }
        }
        resumeAgent(tab.id)
    }

    /// The tab a window closed with "Keep Running" had on this session.
    private func closedTab(on name: String) -> TerminalTab? {
        layout.closedWindows.flatMap(\.tabs).last { HostSessions.session(of: $0, live: [:]) == name }
    }

    /// A session's name when no tab shows it.
    func title(ofSession name: String) -> String {
        closedTab(on: name)?.displayTitle ?? HostSessions.tmuxName(name)
    }

    /// A tmux session closing a tab ends, and how to reach it.
    struct ClosableSession {
        /// The shared name, when it has one (not on a tmux server of its own, `-L`).
        var name: String?
        var tmuxName: String
        /// Set for one on this Mac.
        var onMac: TmuxSessionRef?
        var title: String
        var place: String { onMac == nil ? HostSessions.place(of: tmuxName) : "this Mac" }
    }

    /// The session a tab stands for, attached right now or not.
    func session(of tabID: UUID) -> ClosableSession? {
        guard let wid = windowID(containingTab: tabID), let tab = window(wid)?.tab(tabID) else { return nil }
        if let name = HostSessions.session(of: tab, live: liveRemote) {
            return closable(name, title: tab.displayTitle)
        }
        // ssh to a host this app doesn't manage: only the tab closes.
        guard liveRemote[tabID] == nil, tab.remoteSession == nil, let ref = tab.tmuxSession else { return nil }
        return ClosableSession(name: nil, tmuxName: ref.session, onMac: ref, title: tab.displayTitle)
    }

    private func closable(_ name: String, title: String) -> ClosableSession {
        let tmux = HostSessions.tmuxName(name)
        return ClosableSession(name: name, tmuxName: tmux,
                               onMac: HostSessions.isOnMac(name) ? TmuxSessionRef(session: tmux) : nil, title: title)
    }

    /// Whether a tab stands for a tmux session it isn't attached to now.
    func isDetached(_ tab: TerminalTab) -> Bool {
        (tab.remoteSession != nil || tab.tmuxSession != nil) && liveRemote[tab.id] == nil && liveTmux[tab.id] == nil
    }

    /// Detached, and not on its way back in.
    func isDisconnected(_ tab: TerminalTab) -> Bool { isDetached(tab) && !resumeLaunched.contains(tab.id) }

    /// Lets go of a tab's session and leaves it running: the row stays, dimmed, and a
    /// click connects again. Not for a window's only tab, which is always on screen.
    func disconnect(_ tabID: UUID) {
        guard let wid = windowID(containingTab: tabID), let w = window(wid), w.tabs.count > 1, session(of: tabID) != nil else { return }
        if w.activeTabID == tabID {
            // One that is running already, so this doesn't connect another.
            let recent = (tabHistory[wid]?.entries ?? []).reversed().filter { $0 != tabID && w.tab($0) != nil }
            let i = w.tabs.firstIndex { $0.id == tabID } ?? 0
            let next = recent.first { sessions.existing($0) != nil }
                ?? w.tabs.first { $0.id != tabID && sessions.existing($0.id) != nil }?.id
                ?? w.tabs[i > 0 ? i - 1 : 1].id
            select(next)
        }
        unload(tabID)
    }

    /// Asks, then ends a session no tab shows.
    func requestCloseSession(_ name: String) {
        requestClose(tabs: [], sessions: [name], what: "")
    }

    /// Closes rows: the tabs, and the sessions they (and `names`) stand for. Asks first,
    /// once. `finished` gets whether everything closed; it isn't called on Cancel.
    func requestClose(tabs: [UUID], sessions names: [String] = [], what: String,
                      finished: ((Bool) -> Void)? = nil) {
        let doomed = closing(tabs, names)
        let busy = tabs.filter { session(of: $0) == nil }.compactMap { sessions.runningCommand(of: $0) }
        if doomed.isEmpty {
            guard Confirm.close(what: what, runningCommands: busy, in: NSApp.keyWindow) else { return }
        } else {
            guard Confirm.closeSessions(doomed, alsoRunning: busy) else { return }
        }
        close(tabs: tabs, ending: doomed, finished: finished)
    }

    /// Each session once, also with several tabs on it.
    func closing(_ tabs: [UUID], _ names: [String] = []) -> [ClosableSession] {
        var seen = Set<String>()
        return (tabs.compactMap(session) + names.map { closable($0, title: title(ofSession: $0)) })
            .filter { seen.insert($0.name ?? $0.onMac.map(\.attachCommand) ?? $0.tmuxName).inserted }
    }

    /// Without asking. A tab goes only once its session has ended; one that couldn't be
    /// ended keeps its row, since it is still running.
    func close(tabs: [UUID], ending doomed: [ClosableSession], finished: ((Bool) -> Void)? = nil) {
        tabs.filter { session(of: $0) == nil }.forEach(closeTab)
        end(doomed[...], failed: []) { failed in
            if !failed.isEmpty { Confirm.closeFailed(failed) }
            finished?(failed.isEmpty)
        }
    }

    /// One after the other: they share one ssh connection, which only takes so many at once.
    private func end(_ rest: ArraySlice<ClosableSession>, failed: [ClosableSession],
                     done: @escaping ([ClosableSession]) -> Void) {
        guard let s = rest.first else { return done(failed) }
        // Noted before: once the session ends, its tab may be a plain shell again.
        let tabs = layout.windows.flatMap(\.tabs).map(\.id).filter { id in
            guard let t = session(of: id) else { return false }
            return s.name.map { $0 == t.name } ?? (t.name == nil && t.onMac == s.onMac)
        }
        let after: @MainActor (Bool) -> Void = { [weak self] ok in
            if ok { tabs.forEach { self?.closeTab($0) }; self?.forgetLaunches([s.name].compactMap { $0 }) }
            self?.end(rest.dropFirst(), failed: ok ? failed : failed + [s], done: done)
        }
        if let name = s.name { (s.onMac == nil ? host : mac).kill(name, done: after) }
        else if let ref = s.onMac { HostSessionStore.killOnMac(ref, done: after) }
    }

    /// Closed on another device, or its program exited: the rows go here too.
    func sessionsEnded(_ names: Set<String>) {
        forgetLaunches(names)
        for tab in layout.windows.flatMap(\.tabs) {
            if let name = HostSessions.session(of: tab, live: liveRemote), names.contains(name) { sessionEnded(in: tab.id) }
        }
    }

    /// A tab's session is over, so its row goes; but the tab you are looking at, or one
    /// where something else runs by now, stays as a plain shell.
    func sessionEnded(in tabID: UUID) {
        guard liveRemote[tabID] == nil, liveTmux[tabID] == nil, let wid = windowID(containingTab: tabID) else { return }
        if window(wid)?.activeTabID == tabID || sessions.runningCommand(of: tabID) != nil {
            dismissResume(tabID)
        } else {
            closeTab(tabID)
        }
    }

    /// Puts a session in a group, or (nil) in none, opened or not.
    func moveSession(_ name: String, to groupID: UUID?) {
        if let (_, tabID) = tab(showing: name) {
            if let groupID { addTab(tabID, toGroup: groupID) } else { removeFromGroup(tabID) }
        }
        changeShared { $0.sessions[name] = groupID }
    }

    /// A new group with a session no tab is showing; opens its editor to name it.
    func createGroup(withSession name: String) {
        let used = Set(shared.groups.values.map(\.color))
        let g = TabGroup(color: GroupColor.allCases.first { $0 != .grey && !used.contains($0) } ?? .blue)
        changeShared { $0.set(g); $0.sessions[name] = g.id }
        editingGroupID = g.id
    }

    // MARK: - iCloud

    /// Starts sharing the groups, when this build may use iCloud (a signed release with
    /// its provisioning profile; see scripts/bundle.sh). Otherwise they stay on this Mac.
    func startGroupSync() {
        guard groupSync == nil, let cloud = Self.cloud() else { return }
        let url = supportDirectory.appendingPathComponent("groups-synced.json")
        groupSync = GroupSync(cloud: cloud, baseURL: url, preferLocal: true) { [weak self] in self?.syncGroups() }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.groupSync?.refresh() }
        }
        syncGroups()
        shareAddress()
    }

    /// Tells the iPhone and iPad where the remote host is, and where this Mac's own tmux
    /// sessions are (its Remote Login).
    func shareAddress() {
        groupSync?.hostAddress = HostSessions.host.map { HostAddress(host: $0.address, user: $0.user ?? NSUserName()) }
        let app = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
        guard let tailscale = Shell.which("tailscale") ?? (FileManager.default.isExecutableFile(atPath: app) ? app : nil) else { return }
        Shell.queue.async {
            guard let name = Shell.run(tailscale, ["status", "--json", "--peers=false"]).flatMap(MacAddress.tailnetName) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.groupSync?.macAddress = MacAddress(host: name, user: NSUserName()) }
            }
        }
    }

    private static func cloud() -> KeyValueCloud? {
        #if DEBUG
        if let file = FileKeyValues.fromEnvironment() { return file }
        #endif
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(task, "com.apple.developer.ubiquity-kvstore-identifier" as CFString, nil) != nil
        else { return nil }
        return ICloudKeyValues()
    }

    func syncGroups() {
        guard let groupSync else { return }
        takeOn(groupSync.sync(shared))
    }
}
