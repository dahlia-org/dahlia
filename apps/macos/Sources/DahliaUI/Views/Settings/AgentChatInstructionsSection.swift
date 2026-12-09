import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct AgentChatInstructionsSection: View {
    @Preference private var instructions: String
    @Preference private var useForSummary: Bool
    @State private var isInfoPresented = false

    package init(defaults: UserDefaults? = nil) {
        _instructions = Preference(wrappedValue: "", PreferenceKey(AgentChatInstructions.defaultsKey()), store: defaults)
        _useForSummary = Preference(wrappedValue: false, PreferenceKey(AgentChatInstructions.summaryEnabledKey()), store: defaults)
    }

    package var body: some View {
        Section {
            TextEditor(text: $instructions)
                .multilineTextAlignment(.leading)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 100)
                .accessibilityLabel(L10n.chatCustomInstructions)
            Toggle(L10n.chatCustomInstructionsUseForSummary, isOn: $useForSummary)
                .toggleStyle(.dahliaSwitch)
        } header: {
            HStack {
                Text(L10n.chatCustomInstructions).font(.dahliaSectionHeader)
                Button { isInfoPresented = true } label: {
                    Image(systemName: "info.circle")
                        .dahliaFixedSymbol()
                        .imageScale(.small)
                        .foregroundStyle(DahliaDesign.secondaryTextColor)
                        .padding(2)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onHover { isInfoPresented = $0 }
                .popover(isPresented: $isInfoPresented, arrowEdge: .bottom) {
                    Text(L10n.chatCustomInstructionsInfo)
                        .font(.dahliaBody)
                        .padding(12)
                        .frame(idealWidth: 320)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityLabel(L10n.chatCustomInstructionsDetails)
            }
        } footer: {
            Text(L10n.chatCustomInstructionsHelp)
        }
    }
}
