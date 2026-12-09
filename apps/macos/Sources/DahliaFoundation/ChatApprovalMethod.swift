import Foundation

/// Whether chat asks before changing Dahlia data. Commands and file changes in the working folder are never asked about.
package enum ChatApprovalMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case ask
    case autoReview
    case fullAccess

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .ask: L10n.chatApprovalAsk
        case .autoReview: L10n.chatApprovalAutoReview
        case .fullAccess: L10n.chatApprovalFullAccess
        }
    }

    package var description: String {
        switch self {
        case .ask: L10n.chatApprovalAskDescription
        case .autoReview: L10n.chatApprovalAutoReviewDescription
        case .fullAccess: L10n.chatApprovalFullAccessDescription
        }
    }

    package var systemImage: String {
        switch self {
        case .ask: "hand.raised"
        case .autoReview: "checkmark.shield"
        case .fullAccess: "exclamationmark.shield"
        }
    }
}
