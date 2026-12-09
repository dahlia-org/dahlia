import Foundation

package enum AIAccountProvider: String, CaseIterable, Identifiable, Sendable {
    case chatGPTSubscription
    case databricks

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .chatGPTSubscription:
            L10n.chatGPTSubscription
        case .databricks:
            L10n.databricks
        }
    }
}
