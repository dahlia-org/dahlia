import Foundation

enum ChatApprovalDecision: Equatable, Sendable {
    case accept
    case acceptForSession
    case acceptWithExecpolicyAmendment([String])
    case decline
    case cancel

}
