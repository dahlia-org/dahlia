import DahliaFoundation
import SwiftUI

package struct ChatSendButton: View {
    @Bindable var session: ChatSessionModel
    package let isCommandPressed: Bool

    package var body: some View {
        let mode = session.settings.chatDeliveryMode.resolved(commandPressed: isCommandPressed)
        if session.isGenerating, !session.hasComposerContent {
            ChatActionButton(
                label: L10n.stopGenerating, systemImage: "stop.fill", isEnabled: true, action: session.stop
            )
        } else {
            ChatActionButton(
                label: session.isGenerating ? mode.title : L10n.sendMessage,
                systemImage: session.isGenerating ? mode.symbol : "arrow.up",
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
