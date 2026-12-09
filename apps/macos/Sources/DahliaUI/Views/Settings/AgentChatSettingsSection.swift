import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct AgentChatSettingsSection: View {
    @Preference(UIPreferenceKeys.chatDeliveryMode) private var deliveryMode: ChatDeliveryMode = .queue
    @Preference(UIPreferenceKeys.chatContinueAfterRestart) private var continuesAfterRestart = true

    package var body: some View {
        Section {
            Picker(L10n.chatFollowUpBehavior, selection: $deliveryMode) {
                ForEach(ChatDeliveryMode.allCases, id: \.self) { mode in
                    Text(mode.title).font(.dahliaBody).tag(mode)
                }
            }
            Toggle(isOn: $continuesAfterRestart) {
                Text(L10n.chatContinueAfterRestart)
                Text(L10n.chatContinueAfterRestartHelp)
            }
            .toggleStyle(.dahliaSwitch)
        } header: {
            Text(L10n.chat).font(.dahliaSectionHeader)
        } footer: {
            Text(L10n.chatFollowUpHelp)
        }
    }

    package init() {}
}
