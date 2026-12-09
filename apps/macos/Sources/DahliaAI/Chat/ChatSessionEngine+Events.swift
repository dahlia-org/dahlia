import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import os

package extension ChatSessionEngine {
    func pump(threadID: String, processID: UUID, connection: PiRPCConnection) async {
        do {
            for try await event in connection.events {
                let settled = event.objectValue?["type"]?.stringValue == "agent_settled"
                let bridgeError = settled ? await connection.takeBridgeError() : nil
                try handle(event, threadID: threadID, processID: processID, bridgeError: bridgeError)
            }
            throw PiRuntimeError.backendResetForSafety
        } catch {
            guard sessions[threadID]?.connection === connection else { return }
            let session = sessions.removeValue(forKey: threadID)
            finish(session?.turn, error: error is CancellationError ? PiRuntimeError.backendResetForSafety : error)
            if let session { endTurn(of: session, threadID: threadID, status: "failed") }
            await runtime.close(connection)
        }
    }

    /// Events from a process that is no longer the thread's live process are dropped.
    func handle(_ event: JSONValue, threadID: String, processID: UUID, bridgeError: (any Error)?) throws {
        guard sessions[threadID]?.processID == processID, let object = event.objectValue else { return }
        try handleToolActivity(object, threadID: threadID)
        reportMCPAuthentication(object, threadID: threadID)
        guard var turn = sessions[threadID]?.turn else { return }
        if let message = PiRuntimeService.notification(event) {
            let level = ChatNoticeLevel(rawValue: object["notifyType"]?.stringValue ?? "") ?? .info
            turn.broadcast.yield(.notice(message: message, level: level))
            return
        }
        if try !continuesHandling(object, turn: &turn, threadID: threadID) {
            sessions[threadID]?.turn = turn
            return
        }
        let itemID = "\(turn.wireID)-\(turn.messageIndex)"
        switch object["type"]?.stringValue {
        case "message_update":
            guard let update = object["assistantMessageEvent"]?.objectValue,
                  let delta = update["delta"]?.stringValue else { return }
            switch update["type"]?.stringValue {
            case "text_delta": turn.broadcast.yield(.delta(itemID: itemID, text: delta))
            case "thinking_delta": turn.broadcast.yield(.reasoningDelta(itemID: itemID, summaryIndex: 0, text: delta))
            default: return
            }
        case "message_end":
            guard let message = object["message"]?.objectValue else { return }
            guard message["role"]?.stringValue == "assistant" else {
                try storeDeliveredSteer(message, in: &turn, threadID: threadID)
                break
            }
            let blocks = message["content"]?.arrayValue?.compactMap(\.objectValue) ?? []
            let thinking = PiChatSessionFiles.text(blocks, type: "thinking", key: "thinking")
            let text = PiChatSessionFiles.text(blocks, type: "text", key: "text")
            try countLearningIteration(turn.run, blocks: blocks)
            try history().appendRunResponse(turn.run, items: ChatHistoryCodec.assistantItems(message), text: text)
            if !thinking.isEmpty { turn.broadcast.yield(.reasoningCompleted(itemID: itemID, text: thinking)) }
            if !text.isEmpty { turn.broadcast.yield(.completed(itemID: itemID, text: text)) }
            turn.broadcast.text = ""
            turn.broadcast.reasoning = ""
            turn.broadcast.itemID = nil
            turn.broadcast.activity = nil
            turn.lastError = message["stopReason"]?.stringValue == "error"
                ? message["errorMessage"]?.stringValue ?? "" : nil
            turn.lastErrorProvider = message["provider"]?.stringValue
            turn.messageIndex += 1
        case "agent_settled", "dahlia_prompt_handled", "compaction_end":
            let status = object["aborted"]?.boolValue == true ? "interrupted" : turn.lastError != nil || bridgeError != nil ? "failed" : "idle"
            // A steer the turn ended without delivering stays in history as the last message.
            try history().finishRun(
                turn.id, threadID: threadID, status: status == "idle" ? "completed" : status,
                undelivered: turn.pendingSteers.map(\.item)
            )
            turn.pendingApprovals.values.forEach { $0.resume(returning: .cancel) }
            cancelNativeToolTasks(turn)
            sessions[threadID]?.turn = nil
            newThreads[threadID] = nil
            endSettledRun(turn.id, threadID: threadID, threadStatus: status)
            finishSettledTurn(&turn, object: object, bridgeError: bridgeError)
            Task { await self.closeIfUnused(threadID) }
            return
        default:
            return
        }
        sessions[threadID]?.turn = turn
    }

    /// Records compactions. False when the event leaves the turn as it is: a compaction Pi started on its own when the
    /// context filled, which the turn continues after, or the handled-prompt marker of an earlier turn.
    func continuesHandling(_ object: [String: JSONValue], turn: inout Turn, threadID: String) throws -> Bool {
        switch object["type"]?.stringValue {
        case "compaction_start":
            turn.broadcast.yield(.compactionStarted)
            return false
        case "compaction_end":
            let result = object["result"]?.objectValue
            let compaction = result.flatMap { result in
                result["tokensBefore"]?.intValue.map {
                    ChatCompaction(tokensBefore: $0, tokensAfter: result["estimatedTokensAfter"]?.intValue ?? $0)
                }
            }
            if let compaction {
                // A notification row, so history pages and their partial index already include it without a migration.
                try history().appendItems(threadID: threadID, items: [.object([
                    "type": .string("thread_notification"), "content": .string(""),
                    "compaction": .object([
                        "tokensBefore": .number(Double(compaction.tokensBefore)),
                        "tokensAfter": .number(Double(compaction.tokensAfter)),
                    ]),
                ])], runID: turn.id)
            }
            turn.broadcast.yield(.compactionEnded(compaction))
            guard turn.compacts, object["reason"]?.stringValue == "manual" else { return false }
            try history().confirmSteer(runID: turn.id, finishID: turn.run.recoverySteerFinishID)
            let error = object["errorMessage"]?.stringValue
            // Pi has nothing new to summarize; the request succeeded without a compaction, so it is not a failure.
            if let error, error.hasSuffix("Nothing to compact (session too small)") || error.hasSuffix("Already compacted") {
                turn.lastError = nil
                turn.broadcast.yield(.notice(message: L10n.chatNothingToCompact, level: .info))
            } else {
                turn.lastError = error
            }
            return true
        case "dahlia_prompt_handled":
            return object["turnID"]?.stringValue == turn.wireID
        default:
            return true
        }
    }

    /// A later `compaction_end` replaces it with Pi's own message.
    func setCompactionError(_ message: String, threadID: String, runID: UUID) {
        guard sessions[threadID]?.turn?.id == runID else { return }
        sessions[threadID]?.turn?.lastError = message
    }

    /// The instructions of a `/compact` message, empty when it has none; nil for any other message.
    nonisolated static func compactInstructions(_ inputs: [AgentInput]) -> String? {
        guard case let .text(text)? = textJoined(inputs).first,
              let match = text.wholeMatch(of: /\/compact(?:\s+([\s\S]*))?/) else { return nil }
        return match.1.map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
    }

    func countLearningIteration(_ run: ChatRunRecord, blocks: [[String: JSONValue]]) throws {
        if run.origin == "user", blocks.contains(where: { $0["type"]?.stringValue == "toolCall" }) {
            try learningCount(thread: run.threadID, column: "skillIterations")
        }
    }

    func storeDeliveredSteer(_ message: [String: JSONValue], in turn: inout Turn, threadID: String) throws {
        guard message["role"]?.stringValue == "user" else { return }
        if !turn.sawPrompt {
            turn.sawPrompt = true
            try history().confirmSteer(runID: turn.id, finishID: turn.run.recoverySteerFinishID)
        } else if !turn.pendingSteers.isEmpty {
            let steer = turn.pendingSteers.removeFirst()
            try history().confirmSteer(runID: turn.id, finishID: steer.finishID)
            try history().appendItems(threadID: threadID, items: [steer.item], runID: turn.id)
            if turn.run.origin == "user" {
                try learningCount(thread: threadID, column: "memoryTurns")
            }
        }
    }

    func handleToolActivity(_ object: [String: JSONValue], threadID: String) throws {
        if let activity = ChatToolActivity.fromEvent(object) {
            if activity.status == .running, sessions[threadID]?.profile == .intake {
                sessions[threadID]?.intakeToolCalls += 1
                guard (sessions[threadID]?.intakeToolCalls ?? 0) <= 100 else {
                    throw PiRuntimeError.turnFailed("Intake tool call limit exceeded.")
                }
            }
            if object["type"]?.stringValue == "tool_execution_end", sessions[threadID]?.turn != nil {
                try history().appendItems(threadID: threadID, items: [ChatHistoryCodec.toolResult([
                    "toolCallId": object["toolCallId"] ?? .null, "toolName": object["toolName"] ?? .null,
                    "isError": object["isError"] ?? .bool(false),
                    "content": object["result"]?.objectValue?["content"] ?? object["result"] ?? .null,
                ])])
            }
            sessions[threadID]?.turn?.broadcast.yield(.toolActivity(activity))
        }
    }

    func answer(_ method: String, payload: JSONValue, threadID: String, processID: UUID) async -> JSONValue {
        if Self.settingsToolMethods.contains(method) {
            return await settingsTool(method, payload: payload, threadID: threadID, processID: processID)
        }
        let isLive = sessions[threadID]?.processID == processID
        if method == "calendarTool" {
            return await (try? calendarTool(payload, threadID: threadID, processID: processID))
                ?? .object(["success": .bool(false), "error": .string("The turn stopped.")])
        }
        if method == "approvalCheck" {
            // An agent's thread checks only its Canvas and slides updates and calendar writes here; its other writes never reach approval.
            let isCanvas = payload.objectValue?["server"]?.stringValue == "dahlia"
                && ["update_meeting_canvas", "update_slides"].contains(payload.objectValue?["tool"]?.stringValue)
            let isCalendar = payload.objectValue?["server"]?.stringValue == "calendar"
            guard isLive, let session = sessions[threadID],
                  session.profile == .interactive || (session.profile == .bot && (isCanvas || isCalendar)),
                  session.turn?.stopRequested == false else { return .bool(false) }
            return .bool(Self.approvalRequest(id: UUID.v7().uuidString, payload: payload, mcpServers: session.mcpServers)?.canApprove == true)
        }
        if method == "reviewTriage" {
            guard isLive, reviewTriageEnabled() else { return .null }
            let configuration = try? await runtime.autoReviewTriage()
            guard sessions[threadID]?.processID == processID, reviewTriageEnabled() else { return .null }
            return configuration ?? .null
        }
        if method == "reviewModel" {
            guard isLive else { return .string("") }
            return .string(reviewModel())
        }
        if method == "approvalMode" {
            // Fail closed when the process no longer owns the thread. An agent's thread asks only for its own writes.
            let profile = sessions[threadID]?.profile
            return .string(isLive && (profile == .interactive || profile == .bot) ? effectiveApprovalMethod(threadID).rawValue : "ask")
        }
        // An agent's thread asks the user only about its calendar writes here.
        let profile = sessions[threadID]?.profile
        guard profile == .interactive || (profile == .bot && payload.objectValue?["server"]?.stringValue == "calendar") else {
            return .string("decline")
        }
        guard isLive else { return .string("cancel") }
        return await .string(Self.wireDecision(requestApproval(threadID: threadID, payload: payload)))
    }

    func requestApproval(threadID: String, payload: JSONValue) async -> ChatApprovalDecision {
        let mcpServers = sessions[threadID]?.mcpServers ?? []
        guard let request = Self.approvalRequest(id: UUID.v7().uuidString, payload: payload, mcpServers: mcpServers),
              request.canApprove,
              !Task.isCancelled,
              let turn = sessions[threadID]?.turn, !turn.stopRequested
        else { return .decline }
        let turnID = turn.id
        return await withTaskCancellationHandler {
            await withCheckedContinuation { waiter in
                guard !Task.isCancelled, sessions[threadID]?.turn?.id == turnID,
                      sessions[threadID]?.turn?.stopRequested == false
                else { waiter.resume(returning: .cancel)
                    return
                }
                do {
                    try history().updateThread(id: threadID, status: "waitingForUser")
                    try history().setRunStatus(turnID, status: "waitingForUser")
                } catch {
                    sessions[threadID]?.turn?.broadcast.finish(throwing: error)
                    waiter.resume(returning: .cancel)
                    return
                }
                sessions[threadID]?.turn?.pendingApprovals[request.id] = waiter
                sessions[threadID]?.turn?.broadcast.yield(.approvalRequested(request))
                publishStates()
                runDidSettle(threadID)
            }
        } onCancel: {
            Task {
                do { try await self.decideApproval(turnID: turnID, id: request.id, decision: .cancel) } catch {
                    self.adapters.reportError(error, "chatApprovalCancellation")
                }
            }
        }
    }

    func finish(_ turn: Turn?, error: any Error) {
        guard let turn else { return }
        cancelNativeToolTasks(turn)
        for waiter in turn.pendingApprovals.values {
            waiter.resume(returning: .cancel)
        }
        turn.broadcast.finish(throwing: error)
    }

    func threadID(turnID: UUID) -> String? {
        sessions.first { $0.value.turn?.id == turnID }?.key
    }

    func sessionFile(id: String) async throws -> URL {
        guard let url = try await findSessionFile(id: id) else {
            throw PiRuntimeError.rpcError(code: nil, message: "thread not found")
        }
        return url
    }

    func findSessionFile(id: String) async throws -> URL? {
        try await runtime.requireConfigured()
        let root = try agentLocator.agentURL().appending(path: "sessions")
        // Keep reopening files written by releases that used one subdirectory per Workspace.
        let directories: [URL]
        do { directories = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) } catch CocoaError
            .fileReadNoSuchFile {
            return nil
        }
        let sessionID = try freshSessions[id] ?? history().piSessionID(threadID: id)
        if sessionID == id { try recoverSessionReset(threadID: id, directories: directories) }
        for directory in directories {
            if let url = try PiChatSessionFiles.file(id: sessionID, in: directory) { return url }
        }
        return nil
    }

    func recoverSessionReset(threadID: String, directories: [URL]? = nil) throws {
        let root = try agentLocator.agentURL().appending(path: "sessions")
        let directories = try directories ?? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        try PiChatSessionFiles.recoverReset(
            id: threadID, in: directories, committedSequence: history().freshSessionSequence(threadID: threadID)
        )
    }

    // MARK: Mapping

    nonisolated static func customInstructionsPrompt(_ instructions: String) -> String {
        guard let instructions = instructions.nilIfBlank else { return "" }
        // Pi treats an existing path as a file; keep the heading so a user's path stays literal text.
        return "\n\n# User's custom instructions for AI chat\n" + instructions
    }

    /// Pi prompts are one text message; blocks are rejoined the way `ChatPromptCodec` decodes a single string.
    nonisolated static func textJoined(_ inputs: [AgentInput]) -> [AgentInput] { AgentInputCodec.textJoined(inputs) }

    /// Reads every workspace on this Mac: they all belong to the app's one account.
    nonisolated static let mcpResourceToolNames = ["list_mcp_resources", "read_mcp_resource"]
    nonisolated static let mcpEventToolNames = ["list_mcp_events", "subscribe_mcp_events", "read_mcp_events", "unsubscribe_mcp_events"]

    nonisolated static func mcpCommand(executableURL: URL) -> [String] {
        let launch = switch DahliaApplicationSupport.profile() {
        case .production: [executableURL.path]
        case .development: ["/usr/bin/env", "\(DahliaApplicationSupport.profileEnvironmentKey)=development", executableURL.path]
        }
        return launch + [
            "--write", "--app-internal",
            "--telemetry-origin", "codexChat",
        ]
    }

    nonisolated static func wireDecision(_ decision: ChatApprovalDecision) -> String {
        switch decision {
        case .accept: "accept"
        case .acceptForSession: "acceptForSession"
        case .acceptWithExecpolicyAmendment, .decline: "decline"
        case .cancel: "cancel"
        }
    }

    nonisolated static func approvalRequest(id: String, payload: JSONValue, mcpServers: Set<String> = ["dahlia"]) -> ChatApprovalRequest? {
        guard let object = payload.objectValue else { return nil }
        switch object["kind"]?.stringValue {
        case "commandExecution":
            return try? ChatApprovalNormalizer.request(
                id: id,
                params: [
                    "command": object["command"] ?? .null,
                    "cwd": object["cwd"] ?? .null,
                    "availableDecisions": .array([.string("accept"), .string("decline")]),
                ],
                kind: .commandExecution,
                fileChanges: []
            )
        case "fileChange":
            guard let path = object["path"]?.stringValue else { return nil }
            let change = ChatApprovalRequest.FileChange(
                path: path,
                diff: object["diff"]?.stringValue ?? "",
                kind: object["change"]?.stringValue == "add" ? .add : .update(movePath: nil)
            )
            let snapshot = ChatApprovalNormalizer.boundedFileChangeSnapshot([change])
            return try? ChatApprovalNormalizer.request(
                id: id,
                params: ["availableDecisions": .array([.string("accept"), .string("acceptForSession"), .string("decline")])],
                kind: .fileChange,
                fileChanges: snapshot.changes,
                sourceWasTruncated: snapshot.isTruncated
            )
        case "mcpToolCall":
            guard let server = object["server"]?.stringValue, let tool = object["tool"]?.stringValue else { return nil }
            return try? ChatApprovalNormalizer.request(
                id: id,
                params: [
                    "availableDecisions": .array([.string("accept"), .string("decline")]),
                    "reason": object["reason"] ?? .null,
                ],
                kind: .mcpToolCall,
                fileChanges: [],
                mcpToolCall: ChatApprovalNormalizer.boundedMCPToolCall(
                    server: server,
                    tool: tool,
                    arguments: object["arguments"] ?? .null
                ),
                approvableMCPServers: mcpServers
            )
        case "confirmation":
            // An extension's question (title and message) can carry a server's text; a page URL stays whole up to the bound.
            // `reason` carries Auto review's verdict when it leaves a settings change to the user.
            let text = [object["title"]?.stringValue, object["message"]?.stringValue, object["reason"]?.stringValue]
                .compactMap { $0?.nilIfBlank }.joined(separator: "\n\n")
            return ChatApprovalRequest(
                id: id, kind: .confirmation, reason: String(text.prefix(4096)).nilIfBlank,
                reviewability: text.count > 4096 ? .tooLarge : .ready
            )
        default:
            return nil
        }
    }

    private func reportMCPAuthentication(_ object: [String: JSONValue], threadID: String) {
        // A tool's own error text could name any server; only the chat's registered servers are reported.
        let needingSignIn = Self.mcpServersNeedingSignIn(object).filter { sessions[threadID]?.mcpServers.contains($0) == true }
        if !needingSignIn.isEmpty, let known = sessions[threadID]?.mcpServersNeedingSignIn {
            let servers = Array(Set(known + needingSignIn)).sorted()
            sessions[threadID]?.mcpServersNeedingSignIn = servers
            sessions[threadID]?.turn?.broadcast.yield(.mcpSignInRequired(servers: servers))
        }
    }

    private func finishSettledTurn(_ turn: inout Turn, object: [String: JSONValue], bridgeError: (any Error)?) {
        if object["aborted"]?.boolValue == true {
            turn.broadcast.yield(.interrupted)
            turn.broadcast.finish()
        } else if let error = turn.lastError {
            if let bridgeError {
                turn.broadcast.finish(throwing: bridgeError)
            } else if PiRuntimeService.isAuthenticationFailure(error) {
                turn.broadcast.finish(throwing: PiRuntimeService.signInError(provider: turn.lastErrorProvider))
            } else {
                turn.broadcast.yield(.failed(message: error.nilIfBlank))
                turn.broadcast.finish()
            }
        } else {
            turn.broadcast.yield(.completed(itemID: nil, text: nil))
            turn.broadcast.finish()
        }
    }

}
