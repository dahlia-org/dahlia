import Foundation

package enum PiRuntimeError: LocalizedError, Equatable {
    case helperNotBundled
    /// No `pi` at the path set in Settings, or none found on the search path when it is `nil`.
    case piCommandNotFound(String?)
    case launchFailed(String)
    case notLoggedIn
    /// A model's provider (its Pi provider ID) answered as signed out, such as a sign-in kept from before an upgrade or
    /// a connection signed out since the model was chosen.
    case providerSignInRequired(String)
    case loginFailed(String?)
    case loginPageCouldNotOpen
    case processExited(String?)
    case requestTimedOut(String)
    case invalidProtocolResponse
    case rpcError(code: Int?, message: String)
    case providerAuthenticationFailed(String?)
    case turnFailed(String?)
    case turnInterrupted
    case backendResetForSafety
    case approvalNoLongerPending
    case emptyResponse
    case requestedModelUnavailable(String)

    package var errorDescription: String? {
        switch self {
        case .helperNotBundled: L10n.helperNotBundled
        case let .piCommandNotFound(path): path.map(L10n.piExecutableNotFound) ?? L10n.piCommandNotFound
        case let .launchFailed(detail): L10n.piLaunchFailed(detail)
        case .notLoggedIn: L10n.piNotLoggedIn
        case let .providerSignInRequired(provider):
            L10n.piProviderSignInRequired(PiSubscription(rawValue: provider)?.displayName ?? provider)
        case let .loginFailed(detail): detail.map(L10n.piLoginFailed) ?? L10n.piLoginFailedWithoutDetail
        case .loginPageCouldNotOpen: L10n.piLoginPageCouldNotOpen
        case let .processExited(detail):
            detail.map(L10n.piProcessExitedWithDetail) ?? L10n.piProcessExited
        case let .requestTimedOut(operation): L10n.piRequestTimedOut(operation)
        case .invalidProtocolResponse: L10n.piInvalidResponse
        case let .rpcError(_, message): L10n.piRequestFailed(message)
        case let .providerAuthenticationFailed(detail):
            detail.map(L10n.piRequestFailed) ?? L10n.piTurnFailed
        case let .turnFailed(detail): detail.map(L10n.piRequestFailed) ?? L10n.piTurnFailed
        case .turnInterrupted: L10n.piTurnInterrupted
        case .backendResetForSafety: L10n.aiBackendResetForSafety
        case .approvalNoLongerPending: L10n.approvalNoLongerPending
        case .emptyResponse: L10n.llmErrorEmptyResponse
        case .requestedModelUnavailable(""): L10n.piEnableModel
        case let .requestedModelUnavailable(model): L10n.piRequestedModelUnavailable(model)
        }
    }

    package var isNoActiveTurnToSteer: Bool {
        guard case let .rpcError(_, message) = self else { return false }
        return message.localizedCaseInsensitiveContains("no active turn to steer")
    }

    package var isThreadNotFound: Bool {
        guard case let .rpcError(_, message) = self else { return false }
        return message.localizedCaseInsensitiveContains("thread not found")
    }
}
