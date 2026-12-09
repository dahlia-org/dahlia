import Foundation

package enum ChatTurnEvent: Equatable, Sendable {
    case started(turnID: String)
    case delta(itemID: String, text: String)
    case completed(itemID: String?, text: String?)
    case reasoningDelta(itemID: String, summaryIndex: Int, text: String)
    case reasoningCompleted(itemID: String, text: String)
    case toolActivity(ChatToolActivity)
    case approvalRequested(ChatApprovalRequest)
    case userInputRequested(ChatUserInputRequest)
    case approvalResolved(id: String)
    case interrupted
    case failed(message: String?)
    /// MCP servers whose tools are unavailable until the user signs in to them in Settings.
    case mcpSignInRequired(servers: [String])
    case notice(message: String, level: ChatNoticeLevel = .info)
    case compactionStarted
    /// nil when the compaction failed or was stopped.
    case compactionEnded(ChatCompaction?)

    package var terminalCompletion: Bool? {
        switch self {
        case .completed(itemID: nil, text: _):
            true
        case .interrupted, .failed:
            false
        default:
            nil
        }
    }
}
