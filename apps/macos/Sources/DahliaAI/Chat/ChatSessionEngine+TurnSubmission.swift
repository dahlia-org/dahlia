import DahliaDomain
import DahliaFoundation
import Foundation

extension ChatSessionEngine {
    func configureTurn(
        connection: PiRPCConnection, threadID: String, model: String?, effort: String, approvalMethod: ChatApprovalMethod
    ) async throws -> (connection: PiRPCConnection, model: String?) {
        var connection = connection
        var requestedModel: String?
        if let model = model?.nilIfBlank {
            requestedModel = try await PiRuntimeService.matchingModel(model, in: runtime.models(), directory: runtime.directory)?.model
            try live(threadID, connection)
        }
        if let model = requestedModel, model != sessions[threadID]?.model, let slash = model.firstIndex(of: "/") {
            let parameters: [String: JSONValue] = [
                "provider": .string(String(model[..<slash])),
                "modelId": .string(String(model[model.index(after: slash)...])),
            ]
            do {
                _ = try await connection.request("set_model", parameters)
            } catch PiRuntimeError.rpcError {
                // Pi read models.json when this process started, before the model was turned on in Agents settings or
                // a gateway listed it. No turn runs yet, so the thread reopens from its session file with the current list.
                await closeSession(threadID)
                connection = try await self.connection(threadID: threadID)
                // The reopened session starts from defaults: this turn's account and approval method apply to it too.
                sessions[threadID]?.approvalMethod = approvalMethod
                _ = try await connection.request("set_model", parameters)
            }
            try live(threadID, connection)
            sessions[threadID]?.model = model
        }
        if sessions[threadID]?.effort != effort {
            _ = try await connection.request("set_thinking_level", ["level": .string(PiRuntimeService.thinkingLevel(effort))])
            try live(threadID, connection)
            sessions[threadID]?.effort = effort
        }
        guard try live(threadID, connection).turn == nil else {
            throw PiRuntimeError.rpcError(code: nil, message: "turn already active")
        }

        return (connection, requestedModel)
    }

    func submitTurn(
        _ turn: Turn,
        run: ChatRunRecord,
        connection: PiRPCConnection,
        inputs: [AgentInput],
        notice: JSONValue?,
        model: String?,
        compactInstructions: String?,
        events: AsyncThrowingStream<ChatTurnEvent, any Error>,
        approvalMethod: ChatApprovalMethod
    ) async throws -> ChatTurnHandle {
        if let compactInstructions {
            let fields: [String: JSONValue] = compactInstructions.isEmpty ? [:] : ["customInstructions": .string(compactInstructions)]
            // Pi emits `compaction_end` before it answers, and that event settles the turn. The marker after the answer
            // settles it instead when Pi answered without one, such as a Pi that does not have the command.
            Task {
                do {
                    _ = try await connection.request("compact", fields)
                    try history().confirmSteer(runID: run.id, finishID: run.recoverySteerFinishID)
                } catch {
                    self.setCompactionError(error.localizedDescription, threadID: run.threadID, runID: turn.id)
                }
                await connection.finishHandledPrompt(turnID: turn.wireID)
            }
            return ChatTurnHandle(id: turn.id, events: events, approvalMethod: approvalMethod, isCommand: turn.isCommand)
        }
        do {
            let accepted = try await prepareAndSubmitPrompt(
                inputs,
                run: run,
                turn: turn,
                connection: connection,
                notice: notice,
                model: model
            )
            try history().confirmSteer(runID: run.id, finishID: run.recoverySteerFinishID)
            recordSoulDelivery(threadID: run.threadID, runID: run.id, connection: connection, response: accepted)
            // Pi handled the text itself (for example a `/skill:` expansion error) and starts no run.
            if accepted.objectValue?["disposition"]?.stringValue == "handled", sessions[run.threadID]?.turn?.id == turn.id {
                await connection.finishHandledPrompt(turnID: turn.wireID)
                return ChatTurnHandle(id: turn.id, events: events, approvalMethod: approvalMethod, isCommand: turn.isCommand)
            }
        } catch {
            // Readers that attached while the prompt was pending live only in the stored turn.
            var failed = turn
            if let current = sessions[run.threadID]?.turn, current.id == turn.id {
                failed = current
                sessions[run.threadID]?.turn = nil
            }
            cancelNativeToolTasks(failed)
            failed.broadcast.finish(throwing: error)
            endRun(run.id, threadID: run.threadID, accountID: AppAccount.key, status: "failed")
            // Stopped before Pi acknowledged the prompt, which it may already be running with no turn left to stop it.
            // Closing ends that run; the next turn reopens the thread from its session file.
            if error is CancellationError { await runtime.close(connection) }
            throw error
        }
        return ChatTurnHandle(id: turn.id, events: events, approvalMethod: approvalMethod, isCommand: turn.isCommand)
    }

    func publishTurn(
        _ run: ChatRunRecord,
        inputs: [AgentInput],
        notice: JSONValue?,
        model: String?,
        alreadySaved: Bool,
        startsFreshSession: Bool,
        compacts: Bool,
        continuation: AsyncThrowingStream<ChatTurnEvent, any Error>.Continuation
    ) throws -> Turn {
        let threadID = run.threadID
        var turn = Turn(id: run.id, wireID: UUID.v7().uuidString, run: run)
        turn.compacts = compacts
        turn.isCommand = Self.textJoined(inputs).first?.textValue?.hasPrefix("/") == true
        let readerID = UUID.v7()
        turn.broadcast.readers[readerID] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.detachReader(threadID: threadID, runID: run.id, readerID: readerID) } }
        do {
            if run.origin != LiveCanvasTranscript.origin {
                try saveTurnOpening(
                    run, inputs: inputs, notice: notice, model: model, alreadySaved: alreadySaved, startsFreshSession: startsFreshSession
                )
            }
            try history().setRunStatus(run.id, status: "running")
        } catch {
            endRun(run.id, threadID: threadID, accountID: AppAccount.key, status: "failed", savingThread: false)
            throw error
        }
        sessions[threadID]?.turn = turn
        publishStates()
        sessions[threadID]?.turn?.broadcast.yield(.started(turnID: turn.wireID))
        // The chat clears this report at `.started`; publish it before Pi can stream any output.
        if let servers = sessions[threadID]?.mcpServersNeedingSignIn, !servers.isEmpty {
            sessions[threadID]?.turn?.broadcast.yield(.mcpSignInRequired(servers: servers))
        }
        return turn
    }

}
