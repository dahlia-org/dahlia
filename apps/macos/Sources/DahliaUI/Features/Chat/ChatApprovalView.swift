import DahliaAI
import DahliaFoundation
import SwiftUI

package struct ChatApprovalView: View {
    package let request: ChatApprovalRequest
    package let isDecisionEnabled: Bool
    package let onDecide: (String, ChatApprovalDecision) -> Void

    package var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.title)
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

}
