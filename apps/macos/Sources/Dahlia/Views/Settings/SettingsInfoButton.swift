import SwiftUI

/// An info mark beside a label; hovering, a click, or VoiceOver opens the help as a popover instead of the system tooltip.
struct SettingsInfoButton: View {
    let help: String
    @State private var presentation = SettingsInfoPresentation.hidden

    var body: some View {
        Button { presentation = .activated } label: {
            Image(systemName: "info.circle")
                .dahliaFixedSymbol()
                .foregroundStyle(DahliaDesign.secondaryTextColor)
        }
        .buttonStyle(.borderless)
        .onHover { presentation.updateHover($0) }
        .accessibilityLabel(help)
        .popover(isPresented: Binding(
            get: { presentation != .hidden },
            set: { if !$0 { presentation = .hidden } }
        )) {
            Text(help)
                .font(.dahliaBody)
                .padding(12)
                .frame(idealWidth: 320)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A settings switch whose explanation sits behind an info button instead of a paragraph below it.
struct SettingsInfoToggle: View {
    let title: String
    let help: String
    @Binding var isOn: Bool

    var body: some View {
        LabeledContent {
            Toggle(title, isOn: $isOn).labelsHidden()
        } label: {
            HStack {
                Text(title)
                SettingsInfoButton(help: help)
            }
        }
    }
}
