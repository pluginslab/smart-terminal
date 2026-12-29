import SwiftUI
import SmartTerminalCore

/// Every "+": a click shows the templates.
struct LaunchMenu<Label: View>: View {
    let model: AppModel
    let windowID: UUID
    /// The group the new tab joins.
    let group: UUID?
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            ForEach(model.settings.menu) { t in
                Button { model.launch(t, in: windowID, group: group) } label: {
                    SwiftUI.Label {
                        Text(t.name)
                    } icon: {
                        Image(systemName: t.symbol).foregroundStyle(t.color?.color ?? .primary)
                    }
                }
                .disabled(t.place == .host && model.settings.host == nil)
            }
            Divider()
            Button("Edit Templates…") { model.showSettings(.templates) }
        } label: { label }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("New Session")
    }
}
