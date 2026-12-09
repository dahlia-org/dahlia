import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatSessionEngine {
    nonisolated static let readOmnigentTools = ["omni_list_agents", "omni_list_sessions", "omni_get_session"]

    func omnigentTool(
        _ method: String,
        payload: JSONValue,
        threadID: String,
        processID: UUID,
        execute: (@Sendable (String, [String: JSONValue], UUID) async throws -> JSONValue)? = nil
    ) async throws -> JSONValue {
        let execute = execute ?? adapters.executeOmnigent
        guard let session = sessions[threadID], session.processID == processID, let turn = session.turn,
              !turn.stopRequested, session.profile == .interactive else { throw CancellationError() }
        // The process and its approval prompt use one destination; a settings change cannot redirect a pending call.
        guard let connectionID = session.omnigentConnectionID, connectionID == omnigentConnection() else {
            throw PiRuntimeError.rpcError(code: nil, message: L10n.omnigentConnectionChanged)
        }
        if method == "omni_create_session" {
            if let input = payload.objectValue?["input"]?.stringValue, input.count > 32000 {
                throw PiRuntimeError.rpcError(code: nil, message: "Input exceeds 32000 characters")
            }
            let thread = try history().thread(id: threadID, accountID: AppAccount.key)
            // Work done for another thread never delegates further, as with `delegate_task`.
            guard thread.parentThreadID == nil, turn.run.requestedByThreadID == nil else {
                throw PiRuntimeError.rpcError(code: nil, message: "Work requested by another thread cannot start Omnigent sessions")
            }
        }
        return try await execute(method, payload.objectValue ?? [:], connectionID)
    }
}
