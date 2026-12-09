import DahliaAI
import DahliaFoundation
import Foundation

/// The words of an approval card, shared by the card above the composer and the cards in the conversation.
package extension ChatApprovalRequest {
    var title: String {
        switch kind {
        case .commandExecution: L10n.chatApprovalCommandTitle
        case .fileChange: L10n.chatApprovalFileChangeTitle
        case .mcpToolCall: L10n.chatApprovalMCPToolTitle
        case .confirmation: L10n.chatApprovalConfirmationTitle
        }
    }

    var rejectionTitle: String {
        kind == .confirmation ? L10n.cancel : L10n.chatApprovalDeny
    }

    /// The allowing actions, the one-time approval last so it sits at the trailing edge.
    var approvalActions: [ChatApprovalAction] {
        let actions = actions.filter { $0 != .deny }
        return actions.filter { $0 != .allowOnce } + actions.filter { $0 == .allowOnce }
    }

    func title(for action: ChatApprovalAction) -> String {
        switch action {
        case .allowOnce: kind == .confirmation ? L10n.chatApprovalContinue : L10n.chatApprovalAllowOnce
        case .allowSameFilesForSession: L10n.chatApprovalAllowSameFiles
        case .allowSimilarCommands: L10n.chatApprovalAllowSimilarCommands
        case .deny: L10n.chatApprovalDeny
        }
    }

    func helpText(for action: ChatApprovalAction) -> String? {
        guard case let .allowSimilarCommands(amendment) = action else { return nil }
        return "\(L10n.chatApprovalSimilarCommandScope)\n\(amendment.joined(separator: " "))"
    }

    var reviewabilityMessage: String? {
        switch reviewability {
        case .ready: nil
        case .tooLarge: L10n.chatApprovalDetailsTooLarge
        case .unsupported: L10n.chatApprovalUnsupportedScope
        }
    }

    static func title(for change: FileChange) -> String {
        switch change.kind {
        case .add:
            L10n.chatApprovalAddFile(change.path)
        case .delete:
            L10n.chatApprovalDeleteFile(change.path)
        case let .update(movePath: .some(movePath)):
            L10n.chatApprovalMoveFile(change.path, to: movePath)
        case .update(movePath: nil):
            L10n.chatApprovalUpdateFile(change.path)
        }
    }

    /// The decision for an action index from the conversation: -1 rejects, others index `approvalActions`.
    func decision(forActionIndex index: Int) -> ChatApprovalDecision? {
        if index == -1 { return rejectionDecision }
        return approvalActions.indices.contains(index) ? approvalActions[index].decision : nil
    }
}
