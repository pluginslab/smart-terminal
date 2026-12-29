import AppKit
import SwiftUI
import SmartTerminalCore

/// Smart Terminal's Settings window: one list on the left, one thing at a time on the right.
struct SettingsView: View {
    @Bindable var model: AppModel
    enum Pane: Hashable { case host, appearance, template(UUID) }

    private var templates: [LaunchTemplate] { model.settings.menu }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: Binding(get: { model.settingsPane }, set: { if let p = $0 { model.settingsPane = p } })) {
                    Section("General") {
                        Label("Remote Host", systemImage: "server.rack").tag(Pane.host)
                        Label("Appearance", systemImage: "paintpalette").tag(Pane.appearance)
                    }
                    Section("Templates in the + Menu") {
                        ForEach(templates) { t in
                            Label {
                                Text(t.name.isEmpty ? "Unnamed" : t.name)
                            } icon: {
                                Image(systemName: t.symbol).foregroundStyle(t.color?.color ?? .secondary)
                            }
                            .tag(Pane.template(t.id))
                            .contextMenu {
                                Button("Duplicate") { duplicate(t) }
                                Button("Delete", role: .destructive) { remove(t.id) }
                            }
                        }
                        .onMove { from, to in edit { $0.move(fromOffsets: from, toOffset: to) } }
                    }
                }
                .listStyle(.sidebar)
                Divider()
                HStack {
                    Button { add(LaunchTemplate(name: "New Template", tmux: true, claude: ClaudeOptions())) } label: { Label("New Template", systemImage: "plus") }
                    Spacer()
                    Menu {
                        Button("Duplicate Template") { if let t = current { duplicate(t) } }
                        Button("Delete Template", role: .destructive) { if let t = current { remove(t.id) } }
                    } label: { Image(systemName: "ellipsis") }
                        .menuIndicator(.hidden).fixedSize().disabled(current == nil).accessibilityLabel("Template Actions")
                }
                .buttonStyle(.borderless).padding(10)
            }
            .frame(width: 220)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 780, idealWidth: 860, minHeight: 520, idealHeight: 700)
    }

    @ViewBuilder private var detail: some View {
        switch model.settingsPane {
        case .host: HostPage(model: model)
        case .appearance:
            SettingsPage(title: "Appearance", about: "The colors and font of your terminals. They come from the profiles in Apple’s Terminal app.") {
                AppearancePane(model: model)
            }
        case .template:
            if let t = current {
                TemplatePage(model: model, template: Binding(get: { current ?? t }, set: { new in
                    edit { all in if let i = all.firstIndex(where: { $0.id == new.id }) { all[i] = new } }
                }))
                .id(t.id)
            } else {
                ContentUnavailableView("No Template", systemImage: "plus", description: Text("Pick one on the left, or make a new one."))
            }
        }
    }

    private var current: LaunchTemplate? {
        if case .template(let id) = model.settingsPane { templates.first { $0.id == id } } else { nil }
    }

    private func edit(_ change: (inout [LaunchTemplate]) -> Void) {
        var all = templates
        change(&all)
        model.changeSettings { $0.templates = all }
    }
    private func add(_ t: LaunchTemplate) {
        edit { $0.append(t) }
        model.templateTab = .session
        model.settingsPane = .template(t.id)
    }
    private func duplicate(_ t: LaunchTemplate) {
        var t = t
        t.id = UUID()
        t.name += " copy"
        add(t)
    }
    private func remove(_ id: UUID) {
        guard let i = templates.firstIndex(where: { $0.id == id }) else { return }
        let wasShown = model.settingsPane == .template(id)
        edit { $0.remove(at: i) }
        guard wasShown else { return }
        let next = templates.indices.contains(i) ? templates[i] : templates.last
        model.settingsPane = next.map { .template($0.id) } ?? .host
    }
}

/// A read-only picker of the macOS Terminal app's profiles, shown as live previews.
/// Editing happens in Terminal.
private struct AppearancePane: View {
    @Bindable var model: AppModel
    /// Read once when shown; Terminal's profiles rarely change while this window is open.
    @State private var profiles: [TerminalProfile] = []

    var body: some View {
        let _ = model.profileRevision // keep the selected card in sync after a pick
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if profiles.isEmpty {
                    Text("No Terminal profiles found.")
                        .font(.callout).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 190), spacing: 12)], spacing: 12) {
                        ForEach(profiles, id: \.name) { profile in
                            ProfileCard(profile: profile, selected: profile.name == model.activeProfileName) {
                                model.selectTerminalProfile(profile.name)
                            }
                        }
                    }
                }

                Toggle("Follow Terminal’s default profile", isOn: Binding(
                    get: { TerminalProfile.selectedName == nil },
                    set: { model.selectTerminalProfile($0 ? nil : model.activeProfileName) }))

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary).font(.caption)
                    Text("Profiles — colors, font and cursor — come from the macOS Terminal app, read-only here. To add or edit one, open Terminal and choose Settings ▸ Profiles.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)

                Button {
                    Self.openTerminal()
                } label: {
                    Label("Open Terminal", systemImage: "arrow.up.forward.app")
                }
                .controlSize(.regular)
            }
            .padding(20)
        }
        .onAppear { profiles = model.availableProfiles }
    }

    /// Bring Terminal.app to the front so the person can open Settings ▸ Profiles there.
    static func openTerminal() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

/// One profile shown as a tiny terminal in its own colors, selectable.
private struct ProfileCard: View {
    let profile: TerminalProfile
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("~ % git status").foregroundStyle(Color(nsColor: profile.text))
                    Text("On branch main").foregroundStyle(accent)
                    Text("~ % ▮").foregroundStyle(Color(nsColor: profile.text))
                    Spacer(minLength: 0)
                    HStack(spacing: 2) { swatches }
                }
                .font(.system(size: 9, design: .monospaced))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(8)
                .frame(height: 70)
                .background(Color(nsColor: profile.background))

                HStack(spacing: 4) {
                    Text(profile.name).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 2)
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint).font(.system(size: 12)) }
                }
                .padding(.horizontal, 9).padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(Color(nsColor: .controlBackgroundColor))
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.22),
                                  lineWidth: selected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Profile \(profile.name)")
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    @ViewBuilder private var swatches: some View {
        let colors = profile.ansi.map { Array($0.prefix(8)) } ?? []
        ForEach(Array(colors.enumerated()), id: \.offset) { _, c in
            RoundedRectangle(cornerRadius: 1).fill(Color(nsColor: c)).frame(width: 10, height: 5)
        }
    }

    /// Green (ANSI 2) if the profile defines it, else the text color.
    private var accent: Color {
        if let ansi = profile.ansi, ansi.count > 2 { return Color(nsColor: ansi[2]) }
        return Color(nsColor: profile.text)
    }
}
