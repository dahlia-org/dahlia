import DahliaFoundation
import SwiftUI

package struct ChatSendButton: View {
    @Bindable var session: ChatSessionController
    package let isCommandPressed: Bool

    package var body: some View {
        let mode = session.settings.chatDeliveryMode.resolved(commandPressed: isCommandPressed)
        if session.turnControl.isGenerating, session.turnControl.isReauthenticating || !session.composer.hasComposerContent {
            ChatActionButton(
                label: L10n.stopGenerating, systemImage: "stop.fill", isEnabled: true, action: session.stop
            )
        } else {
            ChatActionButton(
                label: session.turnControl.isGenerating ? mode.title : L10n.sendMessage,
                systemImage: session.turnControl.isGenerating ? mode.symbol : "arrow.up",
                isEnabled: session.canSend,
                action: send
            )
            .help(L10n.chatFollowUpHelp)
        }
    }

    private func send() {
        session.sendDraft(commandPressed: isCommandPressed)
    }

}
