import DahliaAI
import DahliaFoundation
import SwiftUI

package struct ChatApprovalActions: View {
    package let request: ChatApprovalRequest
    package let isDecisionEnabled: Bool
    package let onDecide: (String, ChatApprovalDecision) -> Void

    package var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                denyButton
                Spacer()
                approvalButtons
            }

            VStack(alignment: .trailing, spacing: 8) {
                HStack {
                    denyButton
                    Spacer()
                }
                approvalButtons
            }
        }
    }

    private var denyButton: some View {
        ChatApprovalButton(
            title: request.rejectionTitle,
            prominence: .secondary,
            isEnabled: isDecisionEnabled,
            action: { onDecide(request.id, request.rejectionDecision) }
        )
    }

    private var approvalButtons: some View {
        HStack(spacing: 8) {
            ForEach(request.approvalActions) { action in
                ChatApprovalButton(
                    title: request.title(for: action),
                    helpText: request.helpText(for: action),
                    prominence: action == .allowOnce ? .primary : .secondary,
                    isEnabled: isDecisionEnabled,
                    action: { onDecide(request.id, action.decision) }
                )
            }
        }
    }

}
