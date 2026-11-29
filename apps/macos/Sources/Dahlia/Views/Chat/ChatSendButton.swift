import SwiftUI

struct ChatSendButton: View {
    @Bindable var session: ChatSessionModel
    @AppStorage(AppSettings.chatDeliveryModeUserDefaultsKey) private var deliveryMode: ChatDeliveryMode = .queue
    let isCommandPressed: Bool

    var body: some View {
        let mode = deliveryMode.resolved(commandPressed: isCommandPressed)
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
