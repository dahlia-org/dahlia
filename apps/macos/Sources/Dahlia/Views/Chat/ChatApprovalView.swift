import SwiftUI

struct ChatApprovalView: View {
    let request: ChatApprovalRequest
    let isDecisionEnabled: Bool
    let onDecide: (String, ChatApprovalDecision) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.dahliaBody.weight(.medium))
                .foregroundStyle(DahliaDesign.secondaryTextColor)

            ChatApprovalDetails(request: request)

            ChatApprovalActions(
                request: request,
                isDecisionEnabled: isDecisionEnabled,
                onDecide: onDecide
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background, in: .rect(cornerRadius: ChatDesign.composerCornerRadius))
        .overlay {
            RoundedRectangle(cornerRadius: ChatDesign.composerCornerRadius)
                .stroke(.secondary.opacity(0.2), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.05), radius: 12, y: 3)
    }

    private var title: String {
        switch request.kind {
        case .commandExecution: L10n.chatApprovalCommandTitle
        case .fileChange: L10n.chatApprovalFileChangeTitle
        case .mcpToolCall: L10n.chatApprovalMCPToolTitle
        case .confirmation: L10n.chatApprovalConfirmationTitle
        }
    }
}
