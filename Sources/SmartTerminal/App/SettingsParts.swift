import SwiftUI

/// One option: its name, a line that says what it does, and the control.
struct SettingRow<Control: View>: View {
    let title: String
    let help: String
    @ViewBuilder let control: Control

    init(_ title: String, _ help: String = "", @ViewBuilder control: () -> Control) {
        self.title = title; self.help = help; self.control = control()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if !help.isEmpty {
                    Text(help).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control.labelsHidden().accessibilityLabel(title).accessibilityHint(help)
        }
        .padding(.vertical, 2)
    }
}

/// A text field that looks like one: a box, with an example in it while it's empty.
struct SettingField: View {
    @Binding var text: String
    let example: String
    var width: CGFloat = 230
    var lines = 1

    var body: some View {
        TextField("", text: $text, prompt: Text(example), axis: lines > 1 ? .vertical : .horizontal)
            .lineLimit(1...max(1, lines))
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.leading)
            .autocorrectionDisabled()
            .frame(width: width)
    }
}

/// A page's title and what the page is for.
struct SettingsPage<Content: View>: View {
    let title: String
    let about: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.semibold))
                Text(about).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 4)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Text lists as people type them.
extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
    /// "a, b c" → ["a", "b", "c"]
    var words: [String] { split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init) }
}
