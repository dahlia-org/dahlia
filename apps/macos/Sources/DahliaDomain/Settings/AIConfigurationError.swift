import DahliaFoundation
import Foundation

package enum AIConfigurationError: LocalizedError, Equatable {
    case databricksProfileRequired
    case invalidDatabricksWorkspaceURL
    case accountNotReady
    case updateFailed(String)

    package var errorDescription: String? {
        switch self {
        case .databricksProfileRequired:
            L10n.databricksProfileRequired
        case .invalidDatabricksWorkspaceURL:
            L10n.databricksWorkspaceURLInvalid
        case .accountNotReady:
            L10n.aiAccountConfigurationNotReady
        case let .updateFailed(detail):
            L10n.piConfigurationUpdateFailed(detail)
        }
    }
}
