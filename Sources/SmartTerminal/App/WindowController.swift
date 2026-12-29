import AppKit
import SwiftUI
import SmartTerminalCore

final class TerminalWindow: NSWindow {
    var windowID: UUID!
    /// ⌃V in a terminal; true when the app took it (see ImagePaste.swift).
    var onControlV: (() -> Bool)?

    /// Locked: the lock lies over the window, and a key aimed at a terminal behind
    /// it is dropped here (SwiftTerm's own key handling can't be overridden).
    override func sendEvent(_ event: NSEvent) {
        if AppLock.shared.locked, [.keyDown, .keyUp].contains(event.type), firstResponder is SmartTerminalView {
            return
        }
        if event.type == .keyDown, !event.isARepeat, event.charactersIgnoringModifiers?.lowercased() == "v",
           event.modifierFlags.intersection([.control, .command, .option, .shift]) == .control,
           firstResponder is SmartTerminalView, onControlV?() == true { return }
        super.sendEvent(event)
    }
}

/// One per layout window. Keeps the NSWindow title and frame in sync with the model.
@MainActor
final class WindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    let windowID: UUID
    private let model: AppModel
    /// Set when the model closes the window (moved-out last tab); skips cleanup.
    var closingProgrammatically = false

    init(windowID: UUID, model: AppModel) {
        self.windowID = windowID
        self.model = model
        let frame = model.window(windowID)?.frame.map {
            NSRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height)
        } ?? NSRect(x: 0, y: 0, width: 820, height: 520)

        let window = TerminalWindow(contentRect: frame,
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: false)
        window.windowID = windowID
        window.onControlV = { [weak model] in model?.pasteImageToHost(inWindow: windowID) ?? false }
        window.tabbingMode = .disallowed // we draw our own tabs
        window.isReleasedWhenClosed = false
        if model.sessions.profile.isTranslucent {
            window.isOpaque = false
            window.backgroundColor = .clear
        }
        let host = NSHostingView(rootView: LockGate(windowID: windowID, model: model))
        // No SwiftUI-made toolbar: it can't place items per split-view column, so the
        // columns layout draws its own header under a transparent title bar instead.
        host.sceneBridgingOptions = []
        window.contentView = host
        window.setFrame(frame, display: false)
        if model.window(windowID)?.frame == nil {
            // Cascade from the current key window instead of stacking exactly on top.
            if let key = NSApp.keyWindow {
                window.setFrameTopLeftPoint(key.cascadeTopLeft(from: NSPoint(x: key.frame.minX, y: key.frame.maxY)))
            } else {
                window.center()
            }
        }
        super.init(window: window)
        window.delegate = self
        applyLayoutChrome()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyLayoutChrome() }
        }
        observeTitle()
        storeFrame()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Re-registers on every change (withObservationTracking fires once).
    private func observeTitle() {
        withObservationTracking {
            updateTitle()
        } onChange: { [weak self] in
            DispatchQueue.main.async { self?.observeTitle() }
        }
    }

    private func updateTitle() {
        // Locked: the title would give away folders and what runs in them.
        window?.toolbar?.isVisible = !AppLock.shared.locked
        if AppLock.shared.locked {
            window?.title = "Smart Terminal — Locked"
            window?.makeFirstResponder(nil)
            return
        }
        guard let w = model.window(windowID), let tab = w.activeTab else { return }
        let group = tab.groupID.flatMap { w.group($0) }
        // Terminal.app's layout: folder — program title (verbatim, so Claude Code's ✳ / ◐◓◑◒
        // animation plays here) — process ◂ command — cols×rows. Group and tab name go in front.
        let info = model.titleBars[tab.id]
        let folder = tab.cwd.map(TerminalSession.prettyFolder)
        let program = info?.programTitle?.trimmingCharacters(in: .whitespaces)
        // In columns mode the group is already on screen twice (sidebar and list header).
        let columns = TabLayout.current == .sidebar
        var parts: [String?] = [columns ? nil : group?.name, tab.customTitle]
        parts.append(folder)
        if let program, !program.isEmpty { parts.append(program) }
        else if tab.customTitle == nil, tab.autoTitle != folder { parts.append(tab.autoTitle) }
        parts.append(info?.command)
        if let info, info.cols > 0 { parts.append("\(info.cols)×\(info.rows)") }
        var seen = Set<String>()
        let title = parts.compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: " — ")
        if window?.title != title { window?.title = title }
        if let cwd = tab.cwd, window?.representedURL?.path != cwd {
            window?.representedURL = URL(fileURLWithPath: cwd)
        }
    }

    /// Columns mode runs the content up under the title bar, as Mail does, so the
    /// sidebar starts at the traffic lights and the column headers sit level with them.
    private func applyLayoutChrome() {
        guard let window else { return }
        let columns = TabLayout.current == .sidebar
        guard window.styleMask.contains(.fullSizeContentView) != columns else { return }
        if columns { window.styleMask.insert(.fullSizeContentView) } else { window.styleMask.remove(.fullSizeContentView) }
        // The title stays set (Window menu, Mission Control) but isn't drawn: the headers show it.
        window.titlebarAppearsTransparent = columns
        window.titleVisibility = columns ? .hidden : .visible
        // A toolbar: with one, macOS runs the sidebar's glass up to the window's top so
        // the traffic lights sit inside it, as in Mail. Its only item is the sidebar
        // toggle; the column headers draw their own buttons.
        if columns {
            let toolbar = NSToolbar(identifier: "columns")
            toolbar.displayMode = .iconOnly
            toolbar.delegate = self
            window.toolbar = toolbar
            window.toolbarStyle = .unified
        } else {
            window.toolbar = nil
        }
        updateTitle()
    }

    // MARK: - NSToolbarDelegate

    /// The toggle sits at the sidebar's right edge, before the divider it tracks;
    /// with the sidebar collapsed, macOS keeps it next to the traffic lights.
    private static let toolbarItems: [NSToolbarItem.Identifier] = [.flexibleSpace, .toggleSidebar, .sidebarTrackingSeparator]

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.toolbarItems }
    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { Self.toolbarItems }
    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? { NSToolbarItem(itemIdentifier: id) }

    private func storeFrame() {
        guard let f = window?.frame else { return }
        model.setFrame(WindowFrame(x: f.origin.x, y: f.origin.y, width: f.width, height: f.height), for: windowID)
    }

    // MARK: - NSWindowDelegate

    func windowDidMove(_ notification: Notification) { storeFrame() }
    func windowDidBecomeKey(_ notification: Notification) {
        if let t = model.window(windowID)?.activeTabID { model.clearIndicators(t, reason: "window key") }
    }
    func windowDidEndLiveResize(_ notification: Notification) { storeFrame() }
    func windowDidResize(_ notification: Notification) {
        if window?.inLiveResize == false { storeFrame() } // zoom, tiling, full screen
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let tabs = (model.window(windowID)?.tabs ?? []).map(\.id)
        let sessions = model.closing(tabs)
        let busy = tabs.filter { model.session(of: $0) == nil }.compactMap { model.sessions.runningCommand(of: $0) }
        guard !sessions.isEmpty else { return Confirm.close(what: "this window", runningCommands: busy, in: sender) }
        switch Confirm.closeWindow(sessions, alsoRunning: busy) {
        case .keepRunning: return true
        case .cancel: return false
        case .closeSessions:
            // The window goes with its last tab, or stays with what couldn't be closed.
            model.close(tabs: tabs, ending: sessions)
            return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        if !closingProgrammatically, !(NSApp.delegate as? AppDelegate)!.isTerminating {
            model.windowClosedByUser(windowID)
        }
        (NSApp.delegate as? AppDelegate)?.controllerDidClose(self)
    }
}

enum Confirm {
    @MainActor
    private static func run(_ alert: NSAlert) -> NSApplication.ModalResponse {
        #if DEBUG
        // Automated checks answer without a dialog popping up over your work.
        if let answer = DebugUI.shared.alertAnswer {
            DebugUI.shared.alertAnswer = nil
            DebugUI.shared.lastAlert = ([alert.messageText, alert.informativeText] + alert.buttons.map { "[\($0.title)]" }).joined(separator: " | ")
            return NSApplication.ModalResponse(rawValue: 1000 + (alert.buttons.firstIndex { $0.title == answer } ?? 0))
        }
        #endif
        return alert.runModal()
    }

    /// Asks before closing something that runs non-shell processes. Returns true to proceed.
    @MainActor
    static func close(what: String, runningCommands: [String], in window: NSWindow?) -> Bool {
        guard !runningCommands.isEmpty else { return true }
        let alert = NSAlert()
        alert.messageText = "Do you want to close \(what)?"
        let list = Array(Set(runningCommands)).sorted().joined(separator: ", ")
        alert.informativeText = "Closing will terminate the running processes: \(list)."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        return run(alert) == .alertFirstButtonReturn
    }

    /// Asks for what a template leaves open. Nil on Cancel.
    @MainActor
    static func start(_ template: LaunchTemplate, name: String?, folder: String?) -> (name: String, folder: String)? {
        let alert = NSAlert()
        alert.messageText = template.name
        alert.informativeText = name != nil ? "A session that is already running opens as it is." : ""
        func field(_ value: String?, _ placeholder: String) -> NSTextField? {
            guard let value else { return nil }
            let f = NSTextField(string: value)
            f.placeholderString = placeholder
            f.setAccessibilityLabel(placeholder)
            f.widthAnchor.constraint(equalToConstant: 260).isActive = true
            return f
        }
        let nameField = field(name, "Session name"), folderField = field(folder, "Folder")
        let fields = [nameField, folderField].compactMap { $0 }
        // The panel can only show this Mac's folders.
        let choose = template.place == .mac ? folderField.map(ChooseFolderButton.init(for:)) : nil
        let stack = NSStackView(views: fields.map { f in
            if f === folderField, let choose { NSStackView(views: [f, choose]) } else { f }
        })
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack
        nameField?.nextKeyView = folderField
        folderField?.nextKeyView = choose
        alert.addButton(withTitle: "Start")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = fields.first
        guard run(alert) == .alertFirstButtonReturn else { return nil }
        return (nameField?.stringValue ?? "", folderField?.stringValue ?? "")
    }

    @MainActor
    static func cantStart(_ template: LaunchTemplate, _ error: any Error) {
        let alert = NSAlert()
        alert.messageText = "“\(template.name)” can’t start"
        alert.informativeText = error.localizedDescription
        _ = run(alert)
    }

    /// Asks before closing rows ends their tmux sessions.
    @MainActor
    static func closeSessions(_ sessions: [AppModel.ClosableSession], alsoRunning busy: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = question(sessions)
        alert.informativeText = effect(sessions, busy)
        alert.addButton(withTitle: closeLabel(sessions)).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        return run(alert) == .alertFirstButtonReturn
    }

    enum WindowChoice { case keepRunning, closeSessions, cancel }

    /// Closing a window needn't end its sessions: they go on, listed as not connected.
    @MainActor
    static func closeWindow(_ sessions: [AppModel.ClosableSession], alsoRunning busy: [String]) -> WindowChoice {
        let alert = NSAlert()
        alert.messageText = sessions.count == 1 ? "Keep the session in this window running?"
                                                : "Keep the \(sessions.count) sessions in this window running?"
        var text = "In this window: " + list(sessions) + "."
        if !busy.isEmpty { text += "\n\nEither way, closing ends what runs in its other tabs: \(commands(busy))." }
        alert.informativeText = text
        alert.addButton(withTitle: "Keep Running")
        alert.addButton(withTitle: closeLabel(sessions)).hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        alert.alertStyle = .warning
        return switch run(alert) {
        case .alertFirstButtonReturn: .keepRunning
        case .alertSecondButtonReturn: .closeSessions
        default: .cancel
        }
    }

    @MainActor
    static func closeFailed(_ sessions: [AppModel.ClosableSession]) {
        let alert = NSAlert()
        alert.messageText = "Couldn’t close " + list(sessions)
        alert.informativeText = Set(sessions.map(\.place)).sorted().joined(separator: " and ")
            + " didn’t answer, or the session is still running. It stays in the list."
        alert.alertStyle = .warning
        _ = run(alert)
    }

    private static func question(_ s: [AppModel.ClosableSession]) -> String {
        s.count == 1 ? "Close “\(s[0].title)”?" : "Close \(s.count) sessions?"
    }

    private static func closeLabel(_ s: [AppModel.ClosableSession]) -> String {
        s.count == 1 ? "Close Session" : "Close \(s.count) Sessions"
    }

    private static func effect(_ s: [AppModel.ClosableSession], _ busy: [String]) -> String {
        var text = s.count == 1
            ? "This ends the tmux session “\(s[0].tmuxName)” on \(s[0].place) and what runs in it, also for your other devices."
            : "This ends their tmux sessions and what runs in them, also for your other devices: \(list(s))."
        if !busy.isEmpty { text += "\n\nAlso running: \(commands(busy))." }
        return text
    }

    private static func list(_ s: [AppModel.ClosableSession]) -> String {
        s.map { "“\($0.title)”" }.joined(separator: ", ")
    }

    private static func commands(_ busy: [String]) -> String { Array(Set(busy)).sorted().joined(separator: ", ") }
}
