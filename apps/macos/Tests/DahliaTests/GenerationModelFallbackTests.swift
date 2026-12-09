import DahliaFoundation
import Foundation
import Synchronization
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct GenerationModelFallbackTests {
        @Test(arguments: [nil, "", "primary"] as [String?])
        func disabledOrDuplicateFallbackDoesNotRetry(fallback: String?) async {
            let calls = Mutex<[String?]>([])
            await #expect(throws: PiRuntimeError.emptyResponse) {
                let _: String = try await GenerationModelFallback.run(model: "primary", fallbackModel: fallback) { model in
                    calls.withLock { $0.append(model) }
                    throw PiRuntimeError.emptyResponse
                }
            }
            #expect(calls.withLock { $0 } == ["primary"])
        }

        @Test
        func successfulPrimaryDoesNotUseFallback() async throws {
            let calls = Mutex<[String?]>([])
            let result = try await GenerationModelFallback.run(model: "primary", fallbackModel: "fallback") { model in
                calls.withLock { $0.append(model) }
                return "Valid output"
            }
            #expect(result == "Valid output")
            #expect(calls.withLock { $0 } == ["primary"])
        }

        @Test(arguments: [
            PiRuntimeError.emptyResponse,
            .invalidProtocolResponse,
            .turnFailed("length"),
            .requestedModelUnavailable("primary"),
            .requestTimedOut("generate"),
            .providerSignInRequired("old.cloud.databricks.com"),
        ])
        func generationFailuresTryFallbackOnce(error: PiRuntimeError) async throws {
            let calls = Mutex<[String?]>([])
            let result = try await GenerationModelFallback.run(model: "primary", fallbackModel: "fallback") { model in
                calls.withLock { $0.append(model) }
                if model == "primary" { throw error }
                return "Recovered"
            }
            #expect(result == "Recovered")
            #expect(calls.withLock { $0 } == ["primary", "fallback"])
        }

        @Test
        func failingFallbackPropagatesItsErrorWithoutAnotherAttempt() async {
            let calls = Mutex<[String?]>([])
            await #expect(throws: PiRuntimeError.turnFailed("fallback failed")) {
                let _: String = try await GenerationModelFallback.run(model: "primary", fallbackModel: "fallback") { model in
                    calls.withLock { $0.append(model) }
                    if model == "primary" { throw PiRuntimeError.emptyResponse }
                    throw PiRuntimeError.turnFailed("fallback failed")
                }
            }
            #expect(calls.withLock { $0 } == ["primary", "fallback"])
        }

        @Test(arguments: [PiRuntimeError.turnInterrupted, .backendResetForSafety, .notLoggedIn, .piCommandNotFound(nil)])
        func interruptedOrUnavailableRuntimeDoesNotUseFallback(error: PiRuntimeError) async {
            let calls = Mutex<[String?]>([])
            await #expect(throws: error) {
                let _: String = try await GenerationModelFallback.run(model: "primary", fallbackModel: "fallback") { model in
                    calls.withLock { $0.append(model) }
                    throw error
                }
            }
            #expect(calls.withLock { $0 } == ["primary"])
        }

        @Test
        func unusableSavedModelsRunTheSubstituteOnce() async throws {
            let calls = Mutex<[String?]>([])
            let asked = Mutex<[[GenerationModelFallback.Failure]]>([])
            let result = try await GenerationModelFallback.run(
                model: "old.host/primary", fallbackModel: "fallback",
                substitute: { failures in
                    asked.withLock { $0.append(failures) }
                    return "openai/usable"
                }
            ) { model in
                calls.withLock { $0.append(model) }
                switch model {
                case "old.host/primary": throw PiRuntimeError.providerSignInRequired("old.host")
                case "fallback": throw PiRuntimeError.requestedModelUnavailable("fallback")
                default: return "Recovered"
                }
            }
            #expect(result == "Recovered")
            #expect(calls.withLock { $0 } == ["old.host/primary", "fallback", "openai/usable"])
            #expect(asked.withLock { $0 } == [[
                .init(model: "old.host/primary", signInFailed: true),
                .init(model: "fallback", signInFailed: false),
            ]])
        }

        @Test
        func failingSubstituteIsNotReplacedAgain() async {
            let calls = Mutex<[String?]>([])
            await #expect(throws: PiRuntimeError.providerSignInRequired("openai")) {
                let _: String = try await GenerationModelFallback.run(
                    model: "old.host/primary", fallbackModel: nil, substitute: { _ in "openai/usable" }
                ) { model in
                    calls.withLock { $0.append(model) }
                    throw PiRuntimeError.providerSignInRequired(model == "openai/usable" ? "openai" : "old.host")
                }
            }
            #expect(calls.withLock { $0 } == ["old.host/primary", "openai/usable"])
        }

        @Test(arguments: [PiRuntimeError.emptyResponse, .requestTimedOut("generate"), .invalidProtocolResponse])
        func usablePrimaryDoesNotSubstituteWhenFallbackIsUnavailable(error: PiRuntimeError) async {
            let asked = Mutex(false)
            await #expect(throws: PiRuntimeError.requestedModelUnavailable("fallback")) {
                let _: String = try await GenerationModelFallback.run(
                    model: "primary", fallbackModel: "fallback", substitute: { _ in
                        asked.withLock { $0 = true }
                        return "other"
                    }
                ) { model in
                    if model == "primary" { throw error }
                    throw PiRuntimeError.requestedModelUnavailable("fallback")
                }
            }
            #expect(!asked.withLock { $0 })
        }

        @Test
        func otherFailuresDoNotAskForASubstitute() async {
            let asked = Mutex(false)
            await #expect(throws: PiRuntimeError.emptyResponse) {
                let _: String = try await GenerationModelFallback.run(
                    model: "primary", fallbackModel: nil, substitute: { _ in
                        asked.withLock { $0 = true }
                        return "other"
                    }
                ) { _ in throw PiRuntimeError.emptyResponse }
            }
            #expect(!asked.withLock { $0 })
        }

        @Test
        func cancellationAfterFailureDoesNotStartFallback() async {
            let calls = Mutex<[String?]>([])
            let task = Task {
                let _: String = try await GenerationModelFallback.run(model: "primary", fallbackModel: "fallback") { model in
                    calls.withLock { $0.append(model) }
                    withUnsafeCurrentTask { $0?.cancel() }
                    throw PiRuntimeError.emptyResponse
                }
            }
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(calls.withLock { $0 } == ["primary"])
        }
    }
#endif
