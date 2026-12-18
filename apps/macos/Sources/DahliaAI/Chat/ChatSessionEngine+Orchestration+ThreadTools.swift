import DahliaDomain
import DahliaFoundation
import Foundation

extension ChatSessionEngine {
    func threadTool(_ method: String, payload: JSONValue, threadID: String, processID: UUID) async throws -> JSONValue {
        guard let callerSession = sessions[threadID], callerSession.processID == processID,
              let callerTurn = callerSession.turn, !callerTurn.stopRequested, [.interactive, .bot].contains(callerSession.profile)
        else { throw CancellationError() }
        let store = try history()
        let account = AppAccount.key
        let caller = try store.thread(id: threadID, accountID: account)
        guard runtime.isConfigured,
              sessions[threadID]?.processID == processID,
              sessions[threadID]?.turn?.id == callerTurn.id,
              sessions[threadID]?.turn?.stopRequested == false else { throw CancellationError() }
        // Some models fill every optional field with "" or null; an empty value means the field was left out.
        let args = (payload.objectValue ?? [:]).filter { _, value in
            switch value {
            case .null, .array([]): false
            case let .string(text): text.nilIfBlank != nil
            default: true
            }
        }
        if let text = args["message"]?.stringValue ?? args["task"]?.stringValue, text.count > 32000 { throw PiRuntimeError.rpcError(
            code: nil,
            message: "Input exceeds 32000 characters"
        ) }
        if let key = args["client_request_id"]?.stringValue, key.count > 256 { throw PiRuntimeError.invalidProtocolResponse }
        let readOnly = ["thread_list", "thread_read", "thread_search"].contains(method)
        // Depth is a property of the run, not only of the thread: work done for another thread never delegates further.
        guard readOnly || (caller.parentThreadID == nil && callerTurn.run.requestedByThreadID == nil) else {
            throw PiRuntimeError.rpcError(code: nil, message: "Work requested by another thread has read-only thread tools")
        }
        // Events go to a thread only from an agent's current thread, which reads its own in its inbox.
        guard args["event_ids"] == nil || isSuperAgentThread(threadID) else {
            throw PiRuntimeError.rpcError(code: nil, message: "event_ids are for an agent's own thread")
        }
        if let result = try await untargetedThreadTool(
            method, args: args, caller: caller, callerSession: callerSession, callerTurn: callerTurn, processID: processID
        ) { return result }
        guard let targetID = args["thread_id"]?.stringValue else { throw PiRuntimeError.invalidProtocolResponse }
        let target = try store.thread(id: targetID, accountID: account)
        guard Self.isVisible(target, to: caller) else { throw PiRuntimeError.invalidProtocolResponse }
        if method == "thread_read" { return try readThread(targetID, arguments: args, requesterID: threadID) }
        guard targetID != threadID else { throw PiRuntimeError.rpcError(code: nil, message: "Cannot manage your own thread") }
        switch method {
        case "thread_send":
            return try await sendToThread(targetID, arguments: args, caller: caller, callerTurn: callerTurn)
        case "thread_interrupt":
            return try await interruptThread(targetID, arguments: args, account: account)
        case "thread_update":
            guard let title = args["title"]?.stringValue?.nilIfBlank else { throw PiRuntimeError.invalidProtocolResponse }
            try await renameThread(threadID: targetID, name: String(title.prefix(256)))
            return .object(["thread_id": .string(target.id), "title": .string(String(title.prefix(256)))])
        default: throw PiRuntimeError.invalidProtocolResponse
        }
    }

    /// The thread tools that name no existing thread to act on: listing, searching, starting, and following tasks.
    private func untargetedThreadTool(
        _ method: String,
        args: [String: JSONValue],
        caller: ChatThreadRecord,
        callerSession: Session,
        callerTurn: Turn,
        processID: UUID
    ) async throws -> JSONValue? {
        let store = try history()
        let account = caller.accountID
        let threadID = caller.id
        switch method {
        case "thread_list":
            return try store.toolThreadPage(accountID: account, callerAgentID: caller.agentID, arguments: args)
        case "thread_search":
            return try await searchThreads(args, caller: caller)
        case "thread_launch":
            return try await launchThread(arguments: args, caller: caller, callerSession: callerSession, callerTurn: callerTurn)
        case "delegate_task":
            let started = try await startChildThread(arguments: args, caller: caller, callerSession: callerSession, callerTurn: callerTurn)
            guard args["mode"]?.stringValue == "wait", let child = started.objectValue?["thread_id"]?.stringValue else { return started }
            let seconds = min(max((args["timeout_ms"]?.intValue ?? 45000) / 1000, 1), 45)
            return try await waitForThread(child, runID: nil, seconds: seconds, threadID: threadID, processID: processID, callerTurn: callerTurn)
        case "task_status", "task_cancel":
            guard let taskID = args["task_id"]?.stringValue else { throw PiRuntimeError.invalidProtocolResponse }
            let child = try store.thread(id: taskID, accountID: account)
            guard child.parentThreadID == threadID else {
                throw PiRuntimeError.rpcError(code: nil, message: "No task with that task_id in this thread")
            }
            return method == "task_status" ? try taskStatus(child.id, requesterID: threadID)
                : try await interruptThread(child.id, arguments: [:], account: account)
        case "thread_wait":
            guard let targetID = args["thread_id"]?.stringValue, targetID != threadID else { throw PiRuntimeError.invalidProtocolResponse }
            guard try Self.isVisible(store.thread(id: targetID, accountID: account), to: caller) else {
                throw PiRuntimeError.invalidProtocolResponse
            }
            let seconds = min(max((args["timeout_ms"]?.intValue ?? 30000) / 1000, 1), 60)
            return try await waitForThread(
                targetID, runID: args["run_id"]?.stringValue.flatMap(UUID.init(uuidString:)), seconds: seconds,
                threadID: threadID, processID: processID, callerTurn: callerTurn
            )
        default:
            return nil
        }
    }

    /// Full-text search over threads, leaving out subagent (child) threads as T3's search does.
    private func searchThreads(_ args: [String: JSONValue], caller: ChatThreadRecord) async throws -> JSONValue {
        let account = caller.accountID
        guard let query = args["query"]?.stringValue?.nilIfBlank else { throw PiRuntimeError.invalidProtocolResponse }
        let store = try history()
        let page = try await store.searchThreads(
            accountID: account, query: query, limit: args["limit"]?.intValue ?? 50, callerAgentID: caller.agentID
        )
        return .object([
            "threads": .array(page.threads.map { .object(["id": .string($0.id), "title": .string($0.title)]) }),
            "has_more": .bool(page.hasMore),
        ])
    }

    /// Agents' threads (their conversations and the tasks they delegate) are out of other agents' reach. Threads an agent
    /// launched are ordinary chats, and other chats see agents' threads as before.
    nonisolated static func isVisible(_ thread: ChatThreadRecord, to caller: ChatThreadRecord) -> Bool {
        thread.agentID == nil || caller.agentID == nil || thread.agentID == caller.agentID
    }

    /// A delegated task's state: working while its latest run is queued or running, otherwise its result, which reading
    /// here counts as receiving.
    private func taskStatus(_ childID: String, requesterID: String) throws -> JSONValue {
        let store = try history()
        guard let run = try store.latestRun(threadID: childID) else { throw PiRuntimeError.invalidProtocolResponse }
        let working = ["queued", "running", "waitingForUser"].contains(run.status)
        if !working, run.requestedByThreadID == requesterID {
            try store.markRunsDelivered([run])
        }
        return .object([
            "task_id": .string(childID),
            "run_id": .string(run.id.uuidString),
            "status": .string(run.status),
            "work_state": .string(working ? "working" : "result_available"),
            "summary": working ? .null : .string(run.resultExcerpt),
            "truncated": .bool(run.resultExcerpt.count >= ChatThreadStore.resultExcerptLimit),
        ])
    }

    func readThread(_ targetID: String, arguments args: [String: JSONValue], requesterID: String) throws -> JSONValue {
        let store = try history()
        // Fetched before the read, so a run that settles during it is still announced.
        let settled = try store.undeliveredRuns(requesterID: requesterID).filter { $0.threadID == targetID && $0.status != "waitingForUser" }
        let page = try store.readForTool(threadID: targetID, arguments: args)
        // The requester has the result once it reads to the end; a second copy would only spend its run budget.
        if args["view"]?.stringValue != "activity", page.objectValue?["next_cursor"] == .null, page.objectValue?["complete"] == .bool(true) {
            try store.markRunsDelivered(settled)
        }
        return page
    }

    func sendToThread(
        _ targetID: String, arguments args: [String: JSONValue], caller: ChatThreadRecord, callerTurn: Turn
    ) async throws -> JSONValue {
        guard let message = args["message"]?.stringValue?.nilIfBlank,
              let requestID = args["client_request_id"]?.stringValue?.nilIfBlank else { throw PiRuntimeError.invalidProtocolResponse }
        let mode = args["mode"]?.stringValue ?? "auto"
        // A retry key names one delivery, queued or steered, so it is checked before anything reaches a thread.
        let steerKey = "\(caller.id)|\(callerTurn.run.rootRunID)|\(requestID)"
        let delivered = try history().requestedRun(requesterID: caller.id, rootRunID: callerTurn.run.rootRunID, clientRequestID: requestID)
        if let earlier = delivered ?? steeredRequests[steerKey] {
            guard earlier.threadID == targetID else {
                throw PiRuntimeError.rpcError(code: nil, message: "client_request_id was already used for another thread in this request")
            }
            return runJSON(earlier, delivery: "duplicate")
        }
        let (input, eventIDs) = try messageWithEvents(message, arguments: args, caller: caller)
        // Only the requester may add input to a run: a turn the user or another thread started is never redirected.
        let ownedTurn = try sessions[targetID]?.turn.flatMap { turn in
            try history().run(id: turn.id)?.requestedByThreadID == caller.id ? turn : nil
        }
        if mode == "steer" || (mode == "auto" && ownedTurn != nil) {
            guard let turn = ownedTurn else {
                throw PiRuntimeError.rpcError(code: nil, message: "Only a running run you requested can be steered; use queue")
            }
            try history().validateWorkerTarget(targetID, requesterID: caller.id)
            steeredRequests[steerKey] = turn.run
            if let traceparent = Self.traceparent(args) { traceLinks[targetID, default: []].append(traceparent) }
            do {
                try await steer(threadID: targetID, turnID: turn.wireID, inputs: [.text(agentRequestText(input, callerID: caller.id))])
                try continueTask(targetID, eventIDs: eventIDs, caller: caller)
                return runJSON(turn.run, delivery: "steered")
            } catch {
                steeredRequests[steerKey] = nil
                traceLinks[targetID] = nil
                // The run settled first; auto queues the input as the next run instead.
                guard mode == "auto", sessions[targetID]?.turn?.id != turn.id else { throw error }
            }
        }
        let sender = agent(currentThread: caller.id)?.id
        let run = try queueAgentRun(
            targetID: targetID, caller: caller, turn: callerTurn, input: input, requestID: requestID, arguments: args,
            handoff: sender.map { .continueTask(agentID: $0, eventIDs: eventIDs) }
        )
        // A retry returns its earlier run; the same key for another thread would silently drop this input.
        guard run.threadID == targetID else {
            throw PiRuntimeError.rpcError(code: nil, message: "client_request_id was already used for another thread in this request")
        }
        Task { await self.scheduleRuns(accountID: caller.accountID) }
        return runJSON(run, delivery: "queued")
    }

    /// An agent's message with the events it hands over appended, fenced as data, and their IDs. They must be its own.
    func messageWithEvents(_ message: String, arguments args: [String: JSONValue], caller: ChatThreadRecord) throws
        -> (String, [String]) {
        let ids = args["event_ids"]?.arrayValue?.compactMap(\.stringValue) ?? []
        guard !ids.isEmpty, let agent = agent(currentThread: caller.id) else { return (message, []) }
        let inbox = try inboxService(agent.id)
        do {
            let events = try inbox.undecidedEvents(ids)
            let sources = try Dictionary(uniqueKeysWithValues: inbox.sources().map { ($0.id, $0.name) })
            return (message + Self.handedEvents(events, sources: sources), ids)
        } catch let failure as AgentInboxService.Failure {
            throw PiRuntimeError.rpcError(code: nil, message: failure.message)
        }
    }

    /// When an agent sends to one of its Tasks' threads, the Task is in progress again and the events it handed over are its.
    private func continueTask(_ threadID: String, eventIDs: [String], caller: ChatThreadRecord) throws {
        guard let agent = agent(currentThread: caller.id) else { return }
        try inboxService(agent.id).continueTask(threadID: threadID, eventIDs: eventIDs)
    }

    func interruptThread(_ targetID: String, arguments args: [String: JSONValue], account: String) async throws -> JSONValue {
        let store = try history()
        if let raw = args["run_id"]?.stringValue {
            guard let id = UUID(uuidString: raw), try store.run(id: id)?.threadID == targetID else { throw PiRuntimeError.invalidProtocolResponse }
            if sessions[targetID]?.turn?.run.id == id { await abort(threadID: targetID) } else {
                try store.interruptQueuedRun(id)
            }
            publishStates()
            return .object(["thread_id": .string(targetID), "run_id": .string(raw), "stop_requested": .bool(true)])
        }
        try store.interruptQueuedRuns(accountID: account, threadID: targetID)
        publishStates()
        await abort(threadID: targetID)
        return .object(["thread_id": .string(targetID), "stop_requested": .bool(true)])
    }

}
