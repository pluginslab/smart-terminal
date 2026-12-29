import AppKit
import SmartTerminalCore

/// The system's panel for picking a folder on this Mac.
@MainActor
enum FolderPanel {
    /// Opens at `path`, or the closest folder above it that exists. As a sheet on `window`,
    /// else on its own. `picked` gets the folder with home as "~", and isn't called on Cancel.
    static func choose(from path: String, on window: NSWindow? = nil, picked: @escaping @MainActor (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.message = "Choose the folder to start in."
        panel.prompt = "Choose"
        panel.directoryURL = closest(to: path)
        let done: @MainActor (NSApplication.ModalResponse) -> Void = { answer in
            if answer == .OK, let url = panel.url { picked(TerminalSession.tildePath(url.path)) }
        }
        if let window { panel.beginSheetModal(for: window) { done($0) } } else { done(panel.runModal()) }
    }

    private static func closest(to path: String) -> URL {
        let home = URL(fileURLWithPath: TerminalSession.homeDirectory, isDirectory: true)
        let full = path == "~" || path.hasPrefix("~/") ? home.path + path.dropFirst() : path
        guard full.hasPrefix("/") else { return home }
        var url = URL(fileURLWithPath: full, isDirectory: true)
        var isFolder: ObjCBool = false
        while url.path != "/", !(FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue) {
            url.deleteLastPathComponent()
        }
        return url.path == "/" && full != "/" ? home : url
    }
}

/// A "Choose…" button that fills in a text field, for dialogs built in AppKit.
final class ChooseFolderButton: NSButton {
    private weak var field: NSTextField?

    convenience init(for field: NSTextField) {
        self.init(title: "Choose…", target: nil, action: #selector(choose))
        target = self
        self.field = field
    }

    @objc private func choose() {
        guard let field else { return }
        FolderPanel.choose(from: field.stringValue) { field.stringValue = $0 }
    }
}
