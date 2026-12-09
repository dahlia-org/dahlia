import DahliaFoundation
import Foundation

package enum GenerationModelFallback {
    /// A model that failed, and whether its provider answered as signed out.
    package struct Failure: Equatable, Sendable {
        package let model: String
        package let signInFailed: Bool

        package init(model: String, signInFailed: Bool) {
            self.model = model
            self.signInFailed = signInFailed
        }
    }

    /// Runs `model`, then `fallbackModel` after a generation failure. When the saved models cannot run (unlisted, or
    /// their provider is signed out, as a model chosen before an upgrade or a sign-out can be), runs once the model
    /// `substitute` names instead.
    package static func run<Value: Sendable>(
        model: String?,
        fallbackModel: String?,
        substitute: @Sendable ([Failure]) async -> String? = { _ in nil },
        operation: @Sendable (String?) async throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        var candidates = [model]
        if let fallbackModel = fallbackModel?.nilIfBlank, fallbackModel != model { candidates.append(fallbackModel) }
        var failures: [Failure] = []
        var index = 0
        var substituted = false
        var allModelsUnusable = true
        while true {
            do {
                return try await operation(candidates[index])
            } catch {
                try Task.checkCancellation()
                guard allowsFallback(after: error) else { throw error }
                allModelsUnusable = allModelsUnusable && isUnusableModel(error)
                if let failed = candidates[index] { failures.append(Failure(model: failed, signInFailed: isSignInFailure(error))) }
                index += 1
                if index < candidates.count { continue }
                // Every model tried is known, so the substitute can avoid them.
                guard !substituted, failures.count == index, allModelsUnusable,
                      let next = await substitute(failures), !failures.contains(where: { $0.model == next })
                else { throw error }
                try Task.checkCancellation()
                substituted = true
                candidates.append(next)
            }
        }
    }

    private static func allowsFallback(after error: any Error) -> Bool {
        switch error {
        case PiRuntimeError.emptyResponse, PiRuntimeError.invalidProtocolResponse,
             PiRuntimeError.turnFailed, PiRuntimeError.requestedModelUnavailable,
             PiRuntimeError.requestTimedOut, PiRuntimeError.processExited,
             PiRuntimeError.rpcError, PiRuntimeError.providerAuthenticationFailed,
             PiRuntimeError.providerSignInRequired,
             ScreenshotAnalysisError.invalidResponse:
            true
        default:
            false
        }
    }

    private static func isSignInFailure(_ error: any Error) -> Bool {
        switch error {
        case PiRuntimeError.providerSignInRequired, PiRuntimeError.providerAuthenticationFailed: true
        default: false
        }
    }

    private static func isUnusableModel(_ error: any Error) -> Bool {
        if case PiRuntimeError.requestedModelUnavailable = error { return true }
        return isSignInFailure(error)
    }
}
