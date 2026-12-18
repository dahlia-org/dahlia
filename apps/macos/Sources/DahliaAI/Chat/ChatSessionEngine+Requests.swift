import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import os

package extension ChatSessionEngine {
    nonisolated func models(forceRefresh: Bool) async throws -> [AIModel] { try await runtime.models(forceRefresh: forceRefresh) }

    // MARK: Threads

    func commands(threadID: String?) async throws -> [ChatSlashCommand] {
        let temporaryID = UUID.v7().uuidString
        let connection: PiRPCConnection
        let ownsConnection: Bool
        if let threadID, let session = sessions[threadID], await session.connection.isOpen {
            connection = session.connection
            ownsConnection = false
        } else {
            connection = try await open(threadID: temporaryID, sessionArguments: ["--no-session"], isCommandDiscovery: true)
            ownsConnection = true
        }
        do {
            let response = try await connection.request("get_commands", timeout: .seconds(30))
            guard let commands = response.objectValue?["commands"] else {
                throw PiRuntimeError.invalidProtocolResponse
            }
            // Pi runs `/compact` only through its own RPC command, so `get_commands` does not list it.
            var decoded = try JSONDecoder().decode([ChatSlashCommand].self, from: JSONEncoder().encode(commands))
            if let threadID, try history().hasAssistantReply(threadID: threadID) {
                decoded.append(ChatSlashCommand(name: "compact", description: L10n.chatCompactCommandDescription, source: "builtin"))
            }
            decoded.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            if ownsConnection { await closeSession(temporaryID) }
            return decoded
        } catch {
            if ownsConnection { await closeSession(temporaryID) }
            throw error
        }
    }

    func listThreads(cursor: String?) async throws -> ChatThreadPage {
        try await runtime.requireConfigured()
        return try history().listThreads(accountID: AppAccount.key, cursor: cursor)
    }

    func listSettledThreads(cursor: String?) async throws -> ChatThreadPage {
        try await runtime.requireConfigured()
        return try history().listThreads(accountID: AppAccount.key, cursor: cursor, settled: true)
    }

    func threadCounts() async throws -> (active: Int, settled: Int) {
        try await runtime.requireConfigured()
        return try history().threadCounts(accountID: AppAccount.key)
    }

    func setThreadSettled(id: String, settled: Bool) async throws {
        try await runtime.requireConfigured()
        try history().setSettled(settled, threadID: id, accountID: AppAccount.key)
    }

    func markThreadSeen(id: String, through seq: Int64) async throws {
        try await runtime.requireConfigured()
        try await history().markSeen(id: id, accountID: AppAccount.key, through: seq)
    }

    func loadThread(id: String) async throws -> ChatThread {
        try await runtime.requireConfigured()
        return try await history().loadThread(id: id, accountID: AppAccount.key, approvalMethod: chosenApprovalMethod(id))
    }

    func loadEarlierMessages(threadID: String, cursor: String) async throws -> ChatMessagePage {
        try await runtime.requireConfigured()
        guard let before = Int64(cursor) else { throw PiRuntimeError.invalidProtocolResponse }
        return try await history().earlierMessages(threadID: threadID, accountID: AppAccount.key, before: before)
    }

    /// Restoring history never starts a Pi process.
    func resumeThread(id: String) async throws -> ChatThread {
        try await loadThread(id: id)
    }

    func startThread(model: String?, effort: String) async throws -> ChatThread {
        try await runtime.requireConfigured()
        let directory = try agentLocator.sessionsURL()
        let available = try await runtime.models()
        guard !available.isEmpty else { throw PiRuntimeError.notLoggedIn }
        let selected = try PiRuntimeService.resolvedModel(
            for: AgentRequest(model: model, developerInstructions: "", inputs: [], outputSchema: Data()), in: available, directory: runtime.directory
        )
        guard runtime.isConfigured else { throw AIConfigurationError.accountNotReady }
        let threadID = UUID.v7().uuidString.lowercased()
        try history().createThread(ChatThreadRecord(
            id: threadID,
            accountID: AppAccount.key,
            title: "",
            model: selected.model,
            reasoningEffort: effort,
            createdAt: .now,
            updatedAt: .now
        ))
        newThreads[threadID] = (directory, selected.model)
        return ChatThread(id: threadID, title: "", messages: [], model: selected.model, reasoningEffort: effort)
    }

    func acquireThreadLease(threadID: String) async -> UUID {
        let lease = UUID.v7()
        leases[threadID, default: []].insert(lease)
        return lease
    }

    func releaseThreadLease(threadID: String, leaseID: UUID) async {
        leases[threadID]?.remove(leaseID)
        if leases[threadID]?.isEmpty == true { leases[threadID] = nil }
        await closeIfUnused(threadID)
    }

    func setThreadName(threadID: String, name: String) async {
        do {
            try await renameThread(threadID: threadID, name: name)
        } catch {
            adapters.reportError(error, "chatHistoryTitle")
        }
    }

    func renameThread(threadID: String, name: String) async throws {
        try await runtime.requireConfigured()
        _ = try history().thread(id: threadID, accountID: AppAccount.key)
        try history().updateThread(id: threadID, title: name)
        guard let connection = sessions[threadID]?.connection else {
            pendingNames[threadID] = name
            return
        }
        _ = try? await connection.request("set_session_name", ["name": JSONValue.string(name)])
    }

    func unsubscribe(threadID: String) async {
        leases[threadID] = nil
        newThreads[threadID] = nil
        pendingNames[threadID] = nil
        await closeSession(threadID)
    }

    // MARK: Turns

    func send(
        threadID: String,
        inputs: [AgentInput],
        model: String?,
        effort: String
    ) async throws -> AsyncThrowingStream<ChatTurnEvent, any Error> {
        try await beginTurn(threadID: threadID, inputs: inputs, model: model, effort: effort, approvalMethod: .autoReview).events
    }

    nonisolated func beginTurn(
        threadID: String,
        inputs: [AgentInput],
        model: String?,
        effort: String,
        approvalMethod: ChatApprovalMethod,
        startsFreshSession: Bool = false
    ) async throws -> ChatTurnHandle {
        let interval = ApplicationDiagnostics.performance.beginInterval("ChatTurnAdmission")
        defer { ApplicationDiagnostics.performance.endInterval("ChatTurnAdmission", interval) }
        return try await prepareInteractiveTurn(
            threadID: threadID, inputs: inputs, model: model, effort: effort,
            approvalMethod: approvalMethod, startsFreshSession: startsFreshSession
        )
    }

    internal func prepareInteractiveTurn(
        fromQueue: Bool = false,
        threadID: String,
        inputs: [AgentInput],
        model: String?,
        effort: String,
        approvalMethod: ChatApprovalMethod,
        startsFreshSession: Bool = false
    ) async throws -> ChatTurnHandle {
        let interval = ApplicationDiagnostics.performance.beginInterval("ChatTurnPreparation")
        defer { ApplicationDiagnostics.performance.endInterval("ChatTurnPreparation", interval) }
        let wasSuperAgent = isSuperAgentThread(threadID)
        let followsAutomaticTurn: Bool
        switch startingTurns[threadID] {
        case .automaticAgentTurn where !fromQueue:
            if let pending = scheduledRuns[threadID], pending.origin == "introduction" {
                try history().interruptQueuedRun(pending.id)
            }
            await withCheckedContinuation { startingTurns[threadID] = .handingOff($0) }
            followsAutomaticTurn = true
        case nil:
            startingTurns[threadID] = fromQueue && wasSuperAgent ? .automaticAgentTurn : .preparing
            followsAutomaticTurn = !fromQueue && wasSuperAgent && sessions[threadID]?.turn.map { $0.run.origin != "user" } == true
        default:
            throw PiRuntimeError.rpcError(code: nil, message: "turn already starting")
        }
        defer {
            if followsAutomaticTurn, sessions[threadID]?.turn == nil { runDidSettle(threadID, accountID: AppAccount.key) }
        }
        interactiveActivity.beginTurn()
        do {
            if followsAutomaticTurn {
                try Task.checkCancellation()
                // A timer can need approval. Its subscriber must stay live while the user's input waits.
                if sessions[threadID]?.turn != nil, let handle = try attachedTurn(threadID: threadID) {
                    throw ChatAutomaticTurnInProgress(handle: handle)
                }
            }
            let worker = try history().agents.workerAgent(threadID)?.scopedWorker
            if startsFreshSession { try await prepareFreshSession(threadID: threadID) }
            let handle = try await startTurn(
                threadID: threadID, inputs: inputs, model: model, effort: effort,
                approvalMethod: approvalMethod, wasSuperAgent: wasSuperAgent, worker: worker, startsFreshSession: startsFreshSession
            )
            freshSessions[threadID] = nil
            finishStartingTurn(threadID)
            await closeIfUnused(threadID)
            return handle
        } catch {
            var failure = error
            if let sessionID = freshSessions[threadID] {
                await closeSession(threadID)
                if historyRead("chatResumeIdentity", { try history().piSessionID(threadID: threadID) }) == sessionID {
                    failure = ChatFreshSessionCommittedError(underlyingError: failure)
                }
            }
            freshSessions[threadID] = nil
            finishStartingTurn(threadID)
            if sessions[threadID]?.scopedWorker != nil, sessions[threadID]?.turn == nil {
                await closeSession(threadID)
            } else {
                await closeIfUnused(threadID)
            }
            throw failure
        }
    }

    func preparedApprovalMethod(threadID: String, requested: ChatApprovalMethod) throws -> ChatApprovalMethod {
        var method = requested
        if let scheduled = scheduledRuns[threadID] {
            let parentID = try history().thread(id: threadID, accountID: AppAccount.key).parentThreadID
            let isRequestersChild = parentID != nil && parentID == scheduled.requestedByThreadID
            let requester = scheduled.requestedByThreadID
            let worker = requester.flatMap { workerApprovalMethod(requester: $0, thread: threadID) }
            let ceiling = (worker ?? requester.flatMap(chosenApprovalMethod)).map { Self.stricterApproval(requested, $0) } ?? requested
            // An agent's Task starts at its worker setting, as a child starts at its parent's.
            let own = chosenApprovalMethods[threadID] ?? (isRequestersChild || worker != nil ? ceiling : .autoReview)
            method = Self.stricterApproval(ceiling, own)
        } else {
            chosenApprovalMethods[threadID] = requested
        }
        return try inheritedApprovalMethod(threadID: threadID, requested: method)
    }

    /// The opening Item commits the new binding only once the turn is accepted.
    func prepareFreshSession(threadID: String) async throws {
        guard sessions[threadID]?.turn == nil else { throw PiRuntimeError.rpcError(code: nil, message: "turn already active") }
        freshSessions[threadID] = UUID.v7().uuidString.lowercased()
        await closeSession(threadID)
    }

    func finishStartingTurn(_ threadID: String) {
        if case let .handingOff(user) = startingTurns[threadID] {
            scheduledRuns[threadID] = nil
            startingTurns[threadID] = .preparing
            user.resume()
        } else {
            startingTurns[threadID] = nil
        }
        interactiveActivity.update(isBusy: hasInteractiveWork())
    }

    private func startTurn(
        threadID: String,
        inputs: [AgentInput],
        model: String?,
        effort: String,
        approvalMethod: ChatApprovalMethod,
        wasSuperAgent: Bool,
        worker: ScopedWorker?,
        startsFreshSession: Bool
    ) async throws -> ChatTurnHandle {
        try await runtime.requireConfigured()
        let intake = try writableThreadIntake(threadID)
        var connection = try await connection(threadID: threadID)
        let session = try live(threadID, connection)
        guard session.turn == nil else { throw PiRuntimeError.rpcError(code: nil, message: "turn already active") }
        var approvalMethod = try preparedApprovalMethod(threadID: threadID, requested: approvalMethod)
        sessions[threadID]?.approvalMethod = approvalMethod
        let configured = try await configureTurn(
            connection: connection,
            threadID: threadID,
            model: model,
            effort: effort,
            approvalMethod: approvalMethod
        )
        connection = configured.connection
        let requestedModel = configured.model

        // Reset may replace the bot during any preparation await, even before its process enters `sessions`.
        // Capture that identity before preparation: opening after the reset might already choose an ordinary profile.
        guard !wasSuperAgent || isSuperAgentThread(threadID) else {
            await closeSession(threadID)
            throw CancellationError()
        }
        try await validateUnattendedStart(threadID: threadID, account: AppAccount.key)
        guard try live(threadID, connection).scopedWorker == worker else { throw CancellationError() }
        let runID = UUID.v7()
        var userRun = ChatRunRecord(
            id: runID, threadID: threadID, rootRunID: runID, status: "running",
            input: "", model: requestedModel, effort: effort, approvalMethod: approvalMethod.rawValue, createdAt: .now
        )
        // Every run of the bot's thread is recorded as the bot's, which keeps the thread out of learning for good.
        userRun.profile = try launchProfile(threadID).rawValue
        userRun.origin = intake?.origin ?? userRun.origin
        approvalMethod = try preparedApprovalMethod(threadID: threadID, requested: approvalMethod)
        userRun.approvalMethod = approvalMethod.rawValue
        let preparedRun = scheduledRuns[threadID] ?? userRun
        let (inputs, notice) = try botTurnInputs(preparedRun, inputs)
        let compactInstructions = preparedRun.origin == "schedule" ? nil : Self.compactInstructions(inputs)
        guard compactInstructions == nil || !inputs.contains(where: \.isImageRelated) else {
            throw AgentLearningText.failure(L10n.chatCompactDoesNotSupportImages)
        }
        userRun.input = try ChatHistoryCodec.encodeInputs(inputs)
        let run: ChatRunRecord
        // An intake run is not in the queue: it is saved here with its opening, like a manual one.
        let queued = intake == nil ? scheduledRuns[threadID] : nil
        if let queued {
            guard let claimed = try history().claimQueuedRun(queued, input: userRun.input) else { throw CancellationError() }
            run = claimed
            scheduledRuns[threadID] = nil
        } else {
            run = try history().beginUserRun(
                userRun, worker: worker,
                message: ChatHistoryCodec.user(inputs, startsFreshSession: startsFreshSession, piSessionID: freshSessions[threadID])
            )
        }
        sessions[threadID]?.approvalMethod = approvalMethod
        let (turn, events) = try publishTurn(
            run,
            inputs: inputs,
            notice: notice,
            model: requestedModel,
            alreadySaved: queued == nil,
            startsFreshSession: startsFreshSession,
            compacts: compactInstructions != nil
        )
        return try await submitTurn(
            turn,
            run: run,
            connection: connection,
            inputs: inputs,
            notice: notice,
            model: requestedModel,
            compactInstructions: compactInstructions,
            events: events,
            approvalMethod: approvalMethod
        )
    }

    /// Prepare images, then check ownership and publish receipt immediately before submitting the prompt.
    func prepareAndSubmitPrompt(
        _ inputs: [AgentInput],
        run: ChatRunRecord,
        turn: Turn,
        connection: PiRPCConnection,
        notice: JSONValue?,
        model: String?
    ) async throws -> JSONValue {
        // A shared meeting's screenshots are attached only here, so their bytes never enter the run's saved input.
        let transcriptDelivery = transcriptDeliveries[run.id]
        let promptInputs = run.origin == LiveCanvasTranscript.origin ? await prepareTranscriptInputs(inputs) : inputs
        try Task.checkCancellation()
        let preparedSession = try live(run.threadID, connection)
        guard preparedSession.turn?.id == turn.id, preparedSession.turn?.stopRequested == false,
              transcriptDelivery?.isCancelled != true else { throw CancellationError() }
        if run.origin == LiveCanvasTranscript.origin {
            try saveTurnOpening(run, inputs: inputs, notice: notice, model: model, alreadySaved: false, startsFreshSession: false)
            if let message = notice?.objectValue?["content"]?.stringValue {
                sessions[run.threadID]?.turn?.broadcast.yield(.notice(message: message))
            }
        }
        // Runtime context is delivered by before_agent_start, after Pi parses commands and templates.
        let preface: [AgentInput] = run.origin == "restart" ? [.text(ChatThreadStore.continuePrompt)] : []
        return try await connection.request("prompt", PiRuntimeService.prompt(Self.textJoined(preface + promptInputs)))
    }

    /// A direct manual turn already committed its opening and choices with the run; queued starts append here.
    func saveTurnOpening(
        _ run: ChatRunRecord,
        inputs: [AgentInput],
        notice: JSONValue?,
        model: String?,
        alreadySaved: Bool,
        startsFreshSession: Bool
    ) throws {
        if let notice {
            // Notifications, including crash continuations, never change conversation defaults.
            try history().beginTurn(threadID: run.threadID, message: notice, model: nil, effort: nil, runID: run.id)
        } else if run.requestedByThreadID == nil, run.rootRunID != run.id {
            try history().updateThread(id: run.threadID, status: "running")
        } else {
            if !alreadySaved {
                try history().beginTurn(
                    threadID: run.threadID, message: ChatHistoryCodec.user(
                        inputs,
                        startsFreshSession: startsFreshSession,
                        piSessionID: freshSessions[run.threadID]
                    ),
                    model: model, effort: run.effort, runID: run.id
                )
            }
            if run.origin == "user" {
                try learningCount(thread: run.threadID, column: "memoryTurns")
            }
        }
    }

    /// Servers Pi reports as needing sign-in: its notice once servers connect, or a tool call that failed on it.
    nonisolated static func mcpServersNeedingSignIn(_ event: [String: JSONValue]) -> [String] {
        switch event["type"]?.stringValue {
        case "extension_ui_request":
            guard event["method"]?.stringValue == "notify", let message = event["message"]?.stringValue else { return [] }
            return message.split(separator: "\n").compactMap { line in
                line.wholeMatch(of: /\s+(.+): needs sign-in/).map { String($0.1) }
            }
        case "tool_execution_end":
            guard event["isError"]?.boolValue == true else { return [] }
            let texts = event["result"]?.objectValue?["content"]?.arrayValue?.compactMap { $0.objectValue?["text"]?.stringValue } ?? []
            return texts.compactMap { text in
                text.firstMatch(of: /MCP server "(.+?)" requires sign-in/).map { String($0.1) }
            }
        default:
            return []
        }
    }

    /// Takes effect at the next tool call, including during a running turn, because the extension asks for the mode each time.
    func updateApprovalMethod(threadID: String, approvalMethod: ChatApprovalMethod) async throws -> ChatApprovalMethod {
        let inherited = try inheritedApprovalMethod(threadID: threadID, requested: approvalMethod)
        // Kept without an open process too, so a choice made in a restored view holds for a run another thread requests.
        chosenApprovalMethods[threadID] = inherited
        sessions[threadID]?.approvalMethod = inherited
        return inherited
    }

    func decideApproval(turnID: UUID, id: String, decision: ChatApprovalDecision) async throws {
        guard let threadID = threadID(turnID: turnID),
              let waiter = sessions[threadID]?.turn?.pendingApprovals.removeValue(forKey: id)
        else { throw PiRuntimeError.approvalNoLongerPending }
        defer {
            sessions[threadID]?.turn?.broadcast.yield(.approvalResolved(id: id))
            publishStates()
        }
        do {
            let status = sessions[threadID]?.turn?.pendingApprovals.isEmpty == false ? "waitingForUser" : "running"
            try history().updateThread(id: threadID, status: status)
            try history().setRunStatus(turnID, status: status)
        } catch {
            waiter.resume(returning: .cancel)
            throw error
        }
        waiter.resume(returning: decision)
    }

    func respondToApproval(id: String, decision: ChatApprovalDecision) async {
        guard let turnID = sessions.values.first(where: { $0.turn?.pendingApprovals[id] != nil })?.turn?.id else { return }
        do { try await decideApproval(turnID: turnID, id: id, decision: decision) } catch {
            adapters.reportError(error, "chatApprovalDecision")
        }
    }

    func stopTurn(_ turnID: UUID) async {
        guard let threadID = threadID(turnID: turnID) else { return }
        await interruptActiveTurn(threadID: threadID, turnID: nil)
    }

    func steer(threadID: String, turnID _: String, inputs: [AgentInput]) async throws {
        guard let session = sessions[threadID], let turn = session.turn, turn.run.origin != "introduction", await session.connection.isOpen,
              (try? live(threadID, session.connection))?.turn?.id == turn.id
        else {
            throw PiRuntimeError.rpcError(code: nil, message: "no active turn to steer")
        }
        let item = ChatHistoryCodec.user(inputs, isSteer: true)
        let finishID = try history().appendRecoveryInputs(inputs, runID: turn.id)
        // Queued before the request, since Pi can deliver the steer before its response is handled here.
        sessions[threadID]?.turn?.pendingSteers.append(PendingSteer(item: item, finishID: finishID))
        do {
            _ = try await session.connection.request("steer", PiRuntimeService.prompt(Self.textJoined(inputs)))
            try history().confirmSteer(runID: turn.id, finishID: finishID)
        } catch {
            if let index = sessions[threadID]?.turn?.pendingSteers.firstIndex(where: { $0.item == item }) {
                sessions[threadID]?.turn?.pendingSteers.remove(at: index)
            }
            try history().invalidateRecoveryInput(turn.id)
            throw error
        }
    }

    func interrupt(threadID: String, turnID _: String) async {
        await interruptActiveTurn(threadID: threadID, turnID: nil)
    }

    func interruptActiveTurn(threadID: String, turnID _: String?, stoppingRequest: Bool = true) async {
        do {
            try history().suppressRunNotifications(accountID: AppAccount.key, threadID: threadID)
            try history().interruptQueuedRuns(accountID: AppAccount.key, threadID: threadID)
        } catch {
            adapters.reportError(error, "chatInterrupt")
        }
        publishStates()
        await abort(threadID: threadID, stoppingRequest: stoppingRequest)
        await deliverResults(accountID: AppAccount.key)
    }

    func abort(threadID: String, stoppingRequest: Bool = true) async {
        guard var turn = sessions[threadID]?.turn else { return }
        // An explicit stop also ends automatic restarts from this user request.
        if stoppingRequest {
            do {
                try history().markStoppedByUser(turn.run.id)
            } catch {
                adapters.reportError(error, "chatStopRequest")
            }
        }
        for waiter in turn.pendingApprovals.values {
            waiter.resume(returning: .cancel)
        }
        turn.pendingApprovals.removeAll()
        cancelNativeToolTasks(turn)
        turn.stopRequested = true
        sessions[threadID]?.turn = turn
        _ = try? await sessions[threadID]?.connection.request("abort")
    }

    // MARK: Process

    // The thread's live process, reopening its session file when the process has exited. Concurrent callers share one open.

    private func writableThreadIntake(_ threadID: String) throws -> ChatRunRecord? {
        let record = try history().thread(id: threadID, accountID: AppAccount.key)
        // A thread a scheduled run wrote before agent timers replaced them stays as read-only history.
        guard record.scheduleID == nil else {
            throw AgentLearningText.failure(L10n.agentScheduleReadOnly)
        }
        // An intake thread is read-only like an earlier agent conversation; only its intake runs start in it.
        let intake = scheduledRuns[threadID].flatMap { $0.origin == "intake" ? $0 : nil }
        guard try intake != nil || !history().isRetiredBotThread(threadID) else {
            throw AgentLearningText.failure(L10n.agentBotRetiredReadOnly)
        }
        return intake
    }

}
