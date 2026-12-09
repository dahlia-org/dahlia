import DahliaDomain
import DahliaFoundation
import Foundation

extension ChatSessionEngine: AgentChatRuntime {
    package func performIntake(
        _ run: ChatRunRecord,
        inputs: [AgentInput],
        effort: String,
        completed: @escaping @Sendable (UUID) async throws -> Bool
    ) async throws {
        let handle = try await beginIntakeTurn(run, inputs: inputs, effort: effort)
        defer { withExtendedLifetime(handle) {} }
        for await _ in await observeThreads() where try await completed(handle.id) {
            return
        }
        try Task.checkCancellation()
        throw PiRuntimeError.processExited(nil)
    }
}
