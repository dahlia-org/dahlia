import SwiftUI

/// An info mark beside a label; hovering, a click, or VoiceOver opens the help as a popover instead of the system tooltip.
struct SettingsInfoButton: View {
    let help: String
    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: {
            Image(systemName: "info.circle")
                .dahliaFixedSymbol()
                .foregroundStyle(DahliaDesign.secondaryTextColor)
        }
        .buttonStyle(.borderless)
        .onHover { isPresented = $0 }
        .accessibilityLabel(help)
        .popover(isPresented: $isPresented) {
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
