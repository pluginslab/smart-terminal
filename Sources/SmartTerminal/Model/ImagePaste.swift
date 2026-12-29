import AppKit
import SmartTerminalCore

/// ⌃V in a Claude on the remote host: Claude there can't see this Mac's clipboard, so the
/// app stores the image on the host and pastes its path, which Claude attaches.
extension AppModel {
    /// Whether it took the key. Not without an image, and not in a tab that isn't on the
    /// host: those get their ⌃V. One where no Claude runs (vim) gets it a moment later.
    func pasteImageToHost(inWindow windowID: UUID, image: Data? = nil) -> Bool {
        guard let tabID = window(windowID)?.activeTabID, let host = settings.host,
              let ref = liveRemote[tabID], host.matches(ref.host), let name = ref.session,
              let session = sessions.existing(tabID), let ssh = Shell.which("ssh"),
              let png = image ?? Self.clipboardImage() else { return false }
        let id = UUID()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("smart-terminal-\(id.uuidString).png")
        guard FileManager.default.createFile(atPath: file.path, contents: png, attributes: [.posixPermissions: 0o600]) else { return false }
        let args = HostSessions.imageArguments(session: name, file: id, on: host, via: self.host.reach.via,
                                               controlPath: HostSessionStore.controlPath())
        Shell.queue.async {
            let path = Shell.run(ssh, args, input: file.path, timeout: 60)
            try? FileManager.default.removeItem(at: file)
            DispatchQueue.main.async {
                MainActor.assumeIsolated { [weak session] in
                    guard let session else { return }
                    if let path, path.hasPrefix("/"), path.hasSuffix(".png") {
                        // As a paste, so Claude takes it for a dropped file.
                        session.view.send(txt: "\u{1b}[200~" + path + "\u{1b}[201~")
                    } else {
                        session.view.send(txt: "\u{16}")
                    }
                }
            }
        }
        return true
    }

    /// The clipboard's image as PNG: a picture, or an image file copied in Finder (which
    /// also carries its icon as a picture, so a file decides alone). Never one a password
    /// manager marked.
    static func clipboardImage(_ pb: NSPasteboard = .general) -> Data? {
        let types = pb.types ?? []
        guard !types.contains(.init("org.nspasteboard.ConcealedType")) else { return nil }
        func png(_ d: Data) -> Data? { NSBitmapImageRep(data: d)?.representation(using: .png, properties: [:]) }
        if types.contains(.fileURL) {
            guard let s = pb.string(forType: .fileURL), let url = URL(string: s)?.standardizedFileURL,
                  ["png", "jpg", "jpeg", "gif", "webp", "bmp", "tif", "tiff", "heic"].contains(url.pathExtension.lowercased()),
                  let d = try? Data(contentsOf: url) else { return nil }
            return png(d)
        }
        return pb.data(forType: .png) ?? pb.data(forType: .tiff).flatMap(png)
    }
}
