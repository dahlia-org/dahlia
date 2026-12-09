import DahliaFoundation
import Foundation

package enum ChatApprovalAction: Equatable, Identifiable, Sendable {
    case allowOnce
    case allowSameFilesForSession
    case allowSimilarCommands(amendment: [String])
    case deny

    package var id: String {
        switch self {
        case .allowOnce: "allowOnce"
        case .allowSameFilesForSession: "allowSameFilesForSession"
        case .allowSimilarCommands: "allowSimilarCommands"
        case .deny: "deny"
        }
    }

    package var decision: ChatApprovalDecision {
        switch self {
        case .allowOnce: .accept
        case .allowSameFilesForSession: .acceptForSession
        case let .allowSimilarCommands(amendment): .acceptWithExecpolicyAmendment(amendment)
        case .deny: .decline
        }
    }
}
