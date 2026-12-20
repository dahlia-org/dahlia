import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatSessionEngine {
    /// Modeled on T3's thread tools: a launched thread is top-level and followed by its starter; a delegated task is a
    /// child (a subagent) whose result comes back on its own.
    /// The thread tools reach Dahlia under their own names.
    nonisolated static let threadToolMethods = Set(PiExecutionProfile.readThreadTools + PiExecutionProfile.manageThreadTools)

    func runDidSettle(_ threadID: String, accountID: String? = nil) {
        guard let account = accountID ?? sessions[threadID].map({ _ in AppAccount.key }) else { return }
        Task {
            await scheduleRuns(accountID: account)
            await deliverResults(accountID: account)
        }
    }

    /// Three agent-originated runs per account; user-originated runs bypass this queue.
    func scheduleRuns(accountID: String) async {
        guard !schedulingAccounts.contains(accountID), !stoppingAccounts.contains(accountID) else { return }
        schedulingAccounts.insert(accountID)
        var canReschedule = false
        defer {
            schedulingAccounts.remove(accountID)
            let canStart = (historyRead("chatScheduleQueue") { try history().queuedRuns(accountID: accountID) } ?? []).contains {
                sessions[$0.threadID]?.turn == nil && startingTurns[$0.threadID] == nil
                    && unattendedRunEligible($0, account: accountID)
            }
            let active = sessions.values.filter { AppAccount.key == accountID && $0.turn != nil && $0.turn?.run.origin != "user" }
                .count
            if canReschedule, canStart, active < 3, !stoppingAccounts.contains(accountID) {
                Task { await self.scheduleRuns(accountID: accountID) }
            }
        }
        do {
            try await runtime.requireConfigured()
            guard AppAccount.key == accountID else {
                try history().interruptQueuedRuns(accountID: accountID, preservingSchedules: true)
                publishStates()
                return
            }
            canReschedule = true
            let candidates = try history().queuedRuns(accountID: accountID).map(\.id)
            for id in candidates {
                guard let run = try history().run(id: id), run.status == "queued" else { continue }
                guard unattendedRunEligible(run, account: accountID) else { continue }
                let active = sessions.filter { _, session in
                    AppAccount.key == accountID && session.turn?.run.origin != "user"
                        && session.turn != nil
                }.count
                guard active < 3 else { break }
                guard sessions[run.threadID]?.turn == nil, startingTurns[run.threadID] == nil,
                      try history().run(id: run.id)?.status == "queued" else { continue }
                scheduledRuns[run.threadID] = run
                do {
                    _ = try await prepareInteractiveTurn(
                        fromQueue: true,
                        threadID: run.threadID,
                        inputs: run.origin == "restart" ? ChatHistoryCodec.decodeInputs(run.input) : [.text(run.input)],
                        model: run.model,
                        effort: run.effort,
                        approvalMethod: ChatApprovalMethod(rawValue: run.approvalMethod) ?? .ask
                    )
                } catch {
                    scheduledRuns[run.threadID] = nil
                    // A run that failed after its turn began has already ended; one that never started ends here.
                    if !unattendedRunEligible(run, account: accountID) { continue }
                    if let failed = try history().failQueuedRun(run) {
                        endRun(failed.id, threadID: failed.threadID, accountID: accountID, status: "failed", savingThread: false)
                    }
                }
            }
        } catch {
            canReschedule = false
            adapters.reportError(error, "chatRunQueue")
        }
    }

    /// The queue and its final post-preparation claim use the same current eligibility.
    func unattendedRunEligible(_ run: ChatRunRecord, account _: String) -> Bool {
        if !deletingAgentHomes.isEmpty {
            do {
                let owner = try history().agents.agent(ofThread: run.threadID) ?? history().agents.workerAgent(run.threadID)
                if let owner, deletingAgentHomes.contains(owner.id) { return false }
            } catch { return false }
        }
        if transcriptDeliveries[run.id]?.isCancelled == true { return false }
        // An agent's own automatic turns are always-on work and none starts while recording. The workers it hands work to
        // run while recording, like the user's chats, so it can work during a meeting.
        if run.origin == "intake" || isBotNotice(run), runtime.recordingActivity.current.isActive { return false }
        if isBotNotice(run) { return historyRead("chatAgentPaused") { try inboxService().isPaused() } == false }
        return true
    }

    /// Any unattended turn in an agent's current thread, including task results and restart continuations.
    func isBotNotice(_ run: ChatRunRecord) -> Bool {
        run.origin != "user" && isSuperAgentThread(run.threadID)
    }

    /// An agent's current thread, the one whose thread tools also manage its Tasks.
    func isSuperAgentThread(_ threadID: String) -> Bool {
        agent(currentThread: threadID) != nil
    }

    func validateUnattendedStart(threadID: String, account: String) async throws {
        guard let queued = scheduledRuns[threadID] else { return }
        guard unattendedRunEligible(queued, account: account) else { throw CancellationError() }
        // A notice belongs to an agent's current thread; a thread replaced or left by a deleted agent meanwhile gets none.
        if queued.origin == "bot" || queued.origin == "schedule" || queued.origin == "introduction" {
            try validateBotActivity()
            guard isSuperAgentThread(threadID) else { throw CancellationError() }
        }
        // Its Source may have changed, or its connector been registered again, while Pi started. Only then is the first
        // range pinned, before Pi reads.
        if queued.origin == "intake" {
            let intake = try await orchestrator.intakeContext(threadID: threadID)
            try Task.checkCancellation()
            try validateBotActivity(source: intake.source)
            _ = try inboxService().intakeLowerBound(sourceID: intake.source.id, revision: intake.source.revision, now: intake.startedAt)
        }
    }

    func deliverResults(accountID: String) async {
        guard !stoppingAccounts.contains(accountID) else { return }
        do {
            guard runtime.isConfigured, AppAccount.key == accountID else {
                // Runs that end after their account was switched away never restart a parent when the user returns.
                try history().suppressRunNotifications(accountID: accountID)
                return
            }
            let requesters = try await history().resultRequesters(accountID: accountID)
            for requester in requesters {
                guard sessions[requester]?.turn == nil, startingTurns[requester] == nil, !waitingParents.contains(requester) else { continue }
                guard try !history().queuedRuns(accountID: accountID).contains(where: { $0.threadID == requester }) else { continue }
                // A launched thread waiting for the user shows it on its card; its caller hears once it ends. A subagent's
                // wait still reaches its parent.
                let pending = try history().undeliveredRuns(requesterID: requester).filter {
                    try $0.status != "waitingForUser" || history().thread(id: $0.threadID, accountID: accountID).parentThreadID != nil
                }
                let stopped = try pending.filter {
                    try $0.suppressAutomaticNotification || (history().run(id: $0.rootRunID)?.stoppedByUser == true)
                }
                try history().markRunsDelivered(stopped)
                let runs = pending.filter { run in !stopped.contains(where: { $0.id == run.id }) }
                guard let first = runs.first else { continue }
                let text = try notificationText(runs, accountID: accountID)
                let parent = try history().thread(id: requester, accountID: accountID)
                let id = UUID.v7()
                var run = ChatRunRecord(
                    id: id,
                    threadID: requester,
                    rootRunID: first.rootRunID,
                    status: "queued",
                    input: text,
                    model: unattended(requester, account: accountID)?.model ?? parent.model,
                    effort: unattended(requester, account: accountID)?.effort ?? parent.reasoningEffort ?? "medium",
                    approvalMethod: chosenApprovalMethod(requester)?.rawValue ?? ChatApprovalMethod.autoReview.rawValue,
                    createdAt: .now
                )
                run.profile = try launchProfile(requester).rawValue
                try history().enqueueNotification(run, deliveredRuns: runs)
            }
            await scheduleRuns(accountID: accountID)
        } catch {
            adapters.reportError(error, "chatRunDelivery")
        }
    }

    /// An agent's model and effort for turns that start without the user; other threads keep their own.
    private func unattended(_ threadID: String, account _: String) -> (model: String, effort: String?)? {
        agent(currentThread: threadID)?.settings.unattendedChoice
    }

    func notificationText(_ runs: [ChatRunRecord], accountID: String) throws -> String {
        let results = try runs.map { run -> JSONValue in
            let record = try history().thread(id: run.threadID, accountID: accountID)
            return .object([
                "run_id": .string(run.id.uuidString),
                "thread_id": .string(run.threadID),
                "title": .string(String(record.title.prefix(256))),
                "status": .string(run.status),
                "model": (run.model ?? record.model).map { .string($0) } ?? .null,
                "started_at": run.startedAt.map { .number($0.timeIntervalSince1970) } ?? .null,
                "completed_at": run.completedAt.map { .number($0.timeIntervalSince1970) } ?? .null,
                "excerpt": .string(run.resultExcerpt),
                // The excerpt is a prefix; the full reply stays in the thread for `thread_read`.
                "truncated": .bool(run.resultExcerpt.count >= ChatThreadStore.resultExcerptLimit),
            ])
        }
        let json = try String(decoding: JSONEncoder().encode(JSONValue.array(results)), as: UTF8.self)
        return "<thread_results source=\"dahlia\" untrusted=\"true\">\n\(json)\n</thread_results>"
    }

    func startChildThread(
        arguments args: [String: JSONValue],
        caller: ChatThreadRecord,
        callerSession: Session,
        callerTurn: Turn
    ) async throws -> JSONValue {
        let store = try history()
        let threadID = caller.id
        let account = caller.accountID
        guard let input = args["task"]?.stringValue?.nilIfBlank else { throw PiRuntimeError.invalidProtocolResponse }
        // A retry with the same key returns the task it started; without a key, each call is a new task.
        let requestID = args["client_request_id"]?.stringValue?.nilIfBlank ?? UUID.v7().uuidString
        let rootRunID = callerTurn.run.rootRunID
        if let existing = try store.requestedRun(requesterID: threadID, rootRunID: rootRunID, clientRequestID: requestID) {
            return taskJSON(existing)
        }
        let context = try store.toolContext(arguments: args, accountID: account)
        let child = try await startThread(
            model: args["model"]?.stringValue ?? callerSession.model,
            effort: args["effort"]?.stringValue ?? caller.reasoningEffort ?? "medium"
        )
        do {
            if let existing = try store.requestedRun(requesterID: threadID, rootRunID: rootRunID, clientRequestID: requestID) {
                try store.deleteThread(id: child.id)
                return taskJSON(existing)
            }
            guard sessions[threadID]?.turn?.id == callerTurn.id,
                  sessions[threadID]?.turn?.stopRequested == false else { throw CancellationError() }
            try store.setParent(child.id, parentID: threadID, accountID: account)
            if let title = args["title"]?.stringValue?.nilIfBlank {
                try store.updateThread(id: child.id, title: String(title.prefix(256)))
            }
            let run = try queueAgentRun(
                targetID: child.id,
                caller: caller,
                turn: callerTurn,
                input: input,
                requestID: requestID,
                arguments: args,
                context: context
            )
            Task { await self.scheduleRuns(accountID: account) }
            return taskJSON(run)
        } catch {
            do { try store.deleteThread(id: child.id) } catch {
                adapters.reportError(error, "chatThreadCreationRollback")
            }
            throw error
        }
    }

    private func taskJSON(_ run: ChatRunRecord) -> JSONValue {
        guard case var .object(json) = runJSON(run) else { return runJSON(run) }
        json["task_id"] = .string(run.threadID)
        return .object(json)
    }

    /// A new top-level thread, in the user's history like one they started. Its result does not come back on its own; the
    /// launcher follows it with `thread_read` or `thread_wait`.
    func launchThread(
        arguments args: [String: JSONValue],
        caller: ChatThreadRecord,
        callerSession: Session,
        callerTurn: Turn
    ) async throws -> JSONValue {
        let store = try history()
        guard let title = args["title"]?.stringValue?.nilIfBlank else { throw PiRuntimeError.invalidProtocolResponse }
        // A thread an agent launches is its Task: its result comes back to the agent, and the events it hands over go to it.
        let launcher = agent(currentThread: caller.id)?.id
        let isTask = launcher != nil
        let requestID = args["client_request_id"]?.stringValue?.nilIfBlank ?? UUID.v7().uuidString
        if let existing = try store.idleLaunch(requesterID: caller.id, rootRunID: callerTurn.run.rootRunID, clientRequestID: requestID) {
            return idleLaunchJSON(existing, isTask: isTask)
        }
        if let existing = try store.requestedRun(requesterID: caller.id, rootRunID: callerTurn.run.rootRunID, clientRequestID: requestID) {
            return runJSON(existing)
        }
        let context = try store.toolContext(arguments: args, accountID: caller.accountID)
        let thread = try await startThread(
            model: args["model"]?.stringValue ?? callerSession.model,
            effort: args["effort"]?.stringValue ?? caller.reasoningEffort ?? "medium"
        )
        do {
            // Model discovery yields; a concurrent call may already have committed this request.
            if let existing = try store.idleLaunch(requesterID: caller.id, rootRunID: callerTurn.run.rootRunID, clientRequestID: requestID) {
                try store.deleteThread(id: thread.id)
                return idleLaunchJSON(existing, isTask: isTask)
            }
            if let existing = try store.requestedRun(requesterID: caller.id, rootRunID: callerTurn.run.rootRunID, clientRequestID: requestID) {
                try store.deleteThread(id: thread.id)
                return runJSON(existing)
            }
            guard sessions[caller.id]?.turn?.id == callerTurn.id,
                  sessions[caller.id]?.turn?.stopRequested == false else { throw CancellationError() }
            let (message, eventIDs) = try args["message"]?.stringValue?.nilIfBlank
                .map { try messageWithEvents($0, arguments: args, caller: caller) } ?? (nil, [])
            try store.updateThread(id: thread.id, title: String(title.prefix(256)))
            let handoff = launcher.map {
                AgentTaskHandoff.open(agentID: $0, title: title, instructions: args["message"]?.stringValue ?? "", eventIDs: eventIDs)
            }
            let run = try message.map {
                try queueAgentRun(
                    targetID: thread.id, caller: caller, turn: callerTurn, input: $0, requestID: requestID, arguments: args,
                    context: context, notifiesCaller: isTask, handoff: handoff
                )
            }
            guard let run else {
                try store.recordIdleLaunch(
                    threadID: thread.id,
                    requesterID: caller.id,
                    rootRunID: callerTurn.run.rootRunID,
                    clientRequestID: requestID,
                    handoff: handoff
                )
                return idleLaunchJSON(thread.id, isTask: isTask)
            }
            Task { await self.scheduleRuns(accountID: caller.accountID) }
            guard case var .object(json) = runJSON(run) else { return runJSON(run) }
            json["task"] = .bool(isTask)
            return .object(json)
        } catch {
            do { try store.deleteThread(id: thread.id) } catch {
                adapters.reportError(error, "chatThreadCreationRollback")
            }
            throw error
        }
    }

    private func idleLaunchJSON(_ threadID: String, isTask: Bool) -> JSONValue {
        .object(["thread_id": .string(threadID), "status": .string("idle"), "task": .bool(isTask)])
    }

    /// Waits until the thread's run (its latest, or `runID`) settles or needs the user, or a result of work this thread
    /// requested from it arrives. A result received here is not delivered again.
    func waitForThread(
        _ targetID: String,
        runID: UUID?,
        seconds: Int,
        threadID: String,
        processID: UUID,
        callerTurn: Turn
    ) async throws -> JSONValue {
        let store = try history()
        let account = AppAccount.key
        if let runID { guard try store.run(id: runID)?.threadID == targetID else { throw PiRuntimeError.invalidProtocolResponse } }
        guard waitingParents.insert(threadID).inserted
        else { throw PiRuntimeError.rpcError(code: nil, message: "Already waiting in this thread") }
        defer { waitingParents.remove(threadID) }
        await scheduleRuns(accountID: account)
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while true {
            try Task.checkCancellation()
            // A stop or a turn that is gone ends the wait with a result, not an error the next turn would inherit.
            guard let turn = sessions[threadID]?.turn, turn.id == callerTurn.id, sessions[threadID]?.processID == processID,
                  !turn.stopRequested else { return .object(["error": .string("The wait was stopped")]) }
            let run = try runID.flatMap { try store.run(id: $0) } ?? store.latestRun(threadID: targetID)
            let delivered = try store.undeliveredRuns(requesterID: threadID).filter { $0.threadID == targetID }
            // Results already received do not end a wait; only a new one, or nothing left to wait for, does.
            let pending = run.map { ["queued", "running"].contains($0.status) } ?? false
            let timedOut = ContinuousClock.now >= deadline
            if !delivered.isEmpty || !pending || timedOut {
                try store.markRunsDelivered(delivered)
                return try .object([
                    "run": run.map { runJSON($0) } ?? .null,
                    "results": .string(notificationText(delivered, accountID: account)),
                    "timed_out": .bool(timedOut),
                    "next": timedOut ?
                        .string(
                            "A delegated task's result reaches this thread automatically once it is idle. End your turn instead of waiting again."
                        ) :
                        .null,
                ])
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func queueAgentRun(
        targetID: String,
        caller: ChatThreadRecord,
        turn: Turn,
        input: String,
        requestID: String,
        arguments: [String: JSONValue],
        context: ChatContext? = nil,
        notifiesCaller: Bool = true,
        handoff: AgentTaskHandoff? = nil
    ) throws -> ChatRunRecord {
        guard sessions[caller.id]?.turn?.id == turn.id,
              sessions[caller.id]?.turn?.stopRequested == false else { throw CancellationError() }
        // An agent's own conversation takes only the user's words and Dahlia's notices; the tasks it delegates may be sent more.
        let target = try history().thread(id: targetID, accountID: caller.accountID)
        guard target.scheduleID == nil, target.parentThreadID != nil || !isBotThread(targetID) else {
            throw AgentLearningText.failure(L10n.agentScheduleReadOnly)
        }
        let text = context.map { ChatPromptCodec.encode(text: input, context: $0) } ?? input
        var run = try ChatRunRecord(
            id: .v7(),
            threadID: targetID,
            requestedByThreadID: caller.id,
            rootRunID: turn.run.rootRunID,
            status: "queued",
            input: agentRequestText(text, callerID: caller.id),
            model: arguments["model"]?.stringValue,
            effort: arguments["effort"]?.stringValue ?? caller.reasoningEffort ?? "medium",
            approvalMethod: sessions[caller.id]?.approvalMethod?.rawValue ?? "ask",
            clientRequestID: requestID,
            createdAt: .now,
            requestedByRunID: turn.id
        )
        // A launched thread is followed by its launcher; only delegated work reports back on its own.
        run.suppressAutomaticNotification = !notifiesCaller
        // Super Agent's delegated tasks are its own work, recorded as its, so they stay out of learning too.
        run.profile = try launchProfile(targetID).rawValue
        let queued = try history().enqueueWorkerRun(run, requesterID: caller.id, handoff: handoff)
        if let traceparent = Self.traceparent(arguments) { traceParents[queued.id] = traceparent }
        publishStates()
        return queued
    }

    /// The trace context a thread tool call carries, when it is a W3C `traceparent`.
    nonisolated static func traceparent(_ arguments: [String: JSONValue]) -> TraceContext? {
        guard let value = arguments["traceparent"]?.stringValue,
              let issued = arguments[PiRuntimeService.traceGenerationKey]?.stringValue,
              let generation = UUID(uuidString: issued),
              value.wholeMatch(of: /[0-9a-f]{2}-[0-9a-f]{32}-[0-9a-f]{16}-[0-9a-f]{2}/) != nil else { return nil }
        return TraceContext(traceparent: value, generation: generation)
    }

    /// `otel_context` from a thread's process: the parent of the run it starts, or a link for its running run.
    func traceContext(_ payload: JSONValue, threadID: String) -> JSONValue {
        let context: TraceContext? = if payload.objectValue?["kind"]?.stringValue == "message" {
            traceLinks[threadID]?.isEmpty == false ? traceLinks[threadID]?.removeFirst() : nil
        } else {
            sessions[threadID]?.turn.flatMap { traceParents.removeValue(forKey: $0.run.id) }
        }
        guard let context, payload.objectValue?[PiRuntimeService.traceGenerationKey]?.stringValue == context.generation.uuidString else {
            return .object([:])
        }
        return .object(["traceparent": .string(context.traceparent)])
    }

    /// JSON escaping keeps agent text (including forged closing tags) inside its provenance envelope.
    func agentRequestText(_ input: String, callerID: String) throws -> String {
        guard input.count <= 32000 else {
            throw PiRuntimeError.rpcError(code: nil, message: "Input including handed events exceeds 32000 characters; send fewer events.")
        }
        let payload: JSONValue = .object([
            "thread_id": .string(callerID),
            "input": .string(input),
        ])
        let json = try String(decoding: JSONEncoder().encode(payload), as: UTF8.self)
        return "<thread_request source=\"dahlia\" untrusted=\"true\">\n\(json)\n</thread_request>"
    }

    func runJSON(_ run: ChatRunRecord, delivery: String? = nil) -> JSONValue {
        let status = historyRead("chatRunState") { try history().run(id: run.id) }?.status ?? run.status
        var json: [String: JSONValue] = ["run_id": .string(run.id.uuidString), "thread_id": .string(run.threadID), "status": .string(status)]
        if let delivery { json["delivery"] = .string(delivery) }
        return .object(json)
    }
}
