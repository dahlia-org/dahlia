import DahliaDomain
import DahliaFoundation
import Foundation

package struct SearchFailureDiagnostic: Hashable, Sendable {
    package enum Operation: String, Sendable {
        case indexing = "searchIndexing"
        case imageAnalysis = "screenshotAnalysis"
    }

    package enum Reason: String, CaseIterable, Sendable {
        case configuration, authentication, modelUnavailable, helperUnavailable
        case launchFailed, processExited, timedOut, invalidResponse, providerFailed
        case databaseBusy, databaseFailed, unknown
    }

    package let operation: Operation
    package let reason: Reason

    package init?(error: any Error, operation: Operation) {
        self.operation = operation
        switch error {
        case is CancellationError:
            return nil
        case let error as PiRuntimeError:
            switch error {
            case .turnInterrupted, .backendResetForSafety: return nil
            case .notLoggedIn, .providerSignInRequired, .loginFailed, .loginPageCouldNotOpen, .providerAuthenticationFailed:
                reason = .authentication
            case .requestedModelUnavailable: reason = .modelUnavailable
            case .helperNotBundled, .piCommandNotFound: reason = .helperUnavailable
            case .launchFailed: reason = .launchFailed
            case .processExited: reason = .processExited
            case .requestTimedOut: reason = .timedOut
            case .invalidProtocolResponse, .emptyResponse: reason = .invalidResponse
            case .rpcError, .turnFailed: reason = .providerFailed
            case .approvalNoLongerPending: reason = .unknown
            }
        case is AIConfigurationError:
            reason = .configuration
        case is ScreenshotAnalysisError:
            reason = .invalidResponse
        default:
            if let database = SearchIndexStore.databaseFailure(error) {
                reason = database.isTransient ? .databaseBusy : .databaseFailed
            } else {
                reason = .unknown
            }
        }
    }
}
