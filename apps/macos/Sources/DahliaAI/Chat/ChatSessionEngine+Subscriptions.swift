import DahliaDomain
import DahliaFoundation
import Foundation

package extension ChatSessionEngine {
    /// The threads a conversation started: its children and the threads it sent work to.
    func relatedThreads(parentThreadID: String) async throws -> [ChatThreadSummary] {
        try await runtime.requireConfigured()
        let store = try history()
        _ = try store.thread(id: parentThreadID, accountID: AppAccount.key)
        return try await store.relatedThreads(parentThreadID: parentThreadID, accountID: AppAccount.key)
    }

    func observeThreads() async -> AsyncStream<[ChatRuntimeState]> {
        let id = UUID.v7()
        let (stream, reader) = AsyncStream<[ChatRuntimeState]>.makeStream(bufferingPolicy: .bufferingNewest(1))
        stateReaders[id] = reader
        reader.yield(runtimeStates())
        reader.onTermination = { [weak self] _ in Task { await self?.removeStateReader(id) } }
        return stream
    }

    func removeStateReader(_ id: UUID) { stateReaders[id] = nil }

    func runtimeStates() -> [ChatRuntimeState] {
        var states = sessions.compactMap { id, session -> ChatRuntimeState? in
            guard let turn = session.turn else { return nil }
            return ChatRuntimeState(
                threadID: id,
                accountID: AppAccount.key,
                turnID: turn.id,
                approvals: Array(turn.broadcast.approvals.values).sorted { $0.id < $1.id }
            )
        }
        let active = Set(states.map(\.threadID))
        let queued = historyRead("chatQueuedRuns") { try history().queuedRuns() } ?? []
        var included = active
        for run in queued where !included.contains(run.threadID) {
            if let record = historyRead("chatQueuedThread", { try history().threadRecord(id: run.threadID) }) {
                states.append(ChatRuntimeState(
                    threadID: run.threadID,
                    accountID: record.accountID,
                    turnID: run.id,
                    approvals: [],
                    status: "queued"
                ))
                included.insert(run.threadID)
            }
        }
        for (threadID, settled) in settledRuns where !included.contains(threadID) {
            states.append(ChatRuntimeState(
                threadID: threadID, accountID: settled.accountID, turnID: settled.runID, approvals: [], status: "settled"
            ))
        }
        return states
    }

    func publishStates() {
        interactiveActivity.update(isBusy: hasInteractiveWork())
        let states = runtimeStates()
        for reader in stateReaders.values {
            reader.yield(states)
        }
    }

    internal func subscribe(to turn: inout Turn) -> ChatTurnBroadcast.Stream {
        let threadID = turn.run.threadID
        let runID = turn.id
        return turn.broadcast.subscribe(turnID: turn.wireID) { [weak self] readerID in
            Task { await self?.detachReader(threadID: threadID, runID: runID, readerID: readerID) }
        }
    }

    private func detachReader(threadID: String, runID: UUID, readerID: UUID) {
        guard sessions[threadID]?.turn?.id == runID else { return }
        sessions[threadID]?.turn?.broadcast.detach(readerID)
    }

    /// History and the partial message are captured without an actor suspension, so no event falls between them.
    func attach(threadID: String) async throws -> ChatTurnHandle? {
        try await runtime.requireConfigured()
        return try attachedTurn(threadID: threadID)
    }

    internal func attachedTurn(threadID: String) throws -> ChatTurnHandle? {
        let store = try history()
        let record = try store.thread(id: threadID, accountID: AppAccount.key)
        guard var turn = sessions[threadID]?.turn else { return nil }
        let snapshot = try store.snapshot(of: record, approvalMethod: sessions[threadID]?.approvalMethod)
        let stream = subscribe(to: &turn)
        sessions[threadID]?.turn = turn
        return ChatTurnHandle(
            id: turn.id, events: stream, approvalMethod: sessions[threadID]?.approvalMethod,
            snapshot: snapshot, defersSteering: turn.defersSteering
        )
    }

    func stopAccountRuns(except accountID: String) async {
        await learning.stopAccountRuns(except: accountID)
        let persisted = historyRead("chatActiveAccounts") { try history().activeRunAccounts() } ?? []
        let accounts = Set(sessions.values.map { _ in AppAccount.key } + persisted).subtracting([accountID])
        stoppingAccounts.formUnion(accounts)
        for account in accounts {
            do {
                try history().suppressRunNotifications(accountID: account)
                try history().interruptQueuedRuns(accountID: account, preservingSchedules: true)
            } catch {
                adapters.reportError(error, "chatStopAccount")
            }
        }
        publishStates()
        for (id, _) in sessions where AppAccount.key != accountID {
            await closeSession(id)
        }
        stoppingAccounts.subtract(accounts)
    }

    func chosenApprovalMethod(_ threadID: String) -> ChatApprovalMethod? {
        sessions[threadID]?.approvalMethod ?? chosenApprovalMethods[threadID]
    }

    /// What a tool call is judged by. The thread's method is never looser than the current choice of the thread that
    /// requested the running work, or of its parent, even when that choice changed after the run began.
    func effectiveApprovalMethod(_ threadID: String) -> ChatApprovalMethod {
        guard let session = sessions[threadID], var method = session.approvalMethod else { return .ask }
        guard let record = historyRead("chatApprovalAuthorization", { try history().thread(id: threadID, accountID: AppAccount.key) })
        else { return .ask }
        let parent = record.parentThreadID
        var requester: String?
        if let turn = session.turn {
            guard let saved = historyRead("chatApprovalRun", { try history().run(id: turn.id) }) else { return .ask }
            requester = saved.requestedByThreadID
        }
        if let requester, let chosen = requesterApprovalCeiling(requester, thread: threadID) {
            method = Self.stricterApproval(method, chosen)
        }
        if let parent, let chosen = chosenApprovalMethod(parent) { method = Self.stricterApproval(method, chosen) }
        return method
    }

    /// What work a thread requested may not be looser than: an agent's worker setting for its Tasks, else its own choice.
    func requesterApprovalCeiling(_ requester: String, thread threadID: String) -> ChatApprovalMethod? {
        workerApprovalMethod(requester: requester, thread: threadID) ?? chosenApprovalMethod(requester)
    }

    func inheritedApprovalMethod(threadID: String, requested: ChatApprovalMethod) throws -> ChatApprovalMethod {
        guard sessions[threadID] != nil else { return requested }
        let record = try history().thread(id: threadID, accountID: AppAccount.key)
        guard let parent = record.parentThreadID else { return requested }
        let parentMethod = chosenApprovalMethod(parent) ?? .autoReview
        return Self.stricterApproval(requested, parentMethod)
    }

    nonisolated static func stricterApproval(_ left: ChatApprovalMethod, _ right: ChatApprovalMethod) -> ChatApprovalMethod {
        let order: [ChatApprovalMethod] = [.ask, .autoReview, .fullAccess]
        return order[min(order.firstIndex(of: left) ?? 0, order.firstIndex(of: right) ?? 0)]
    }
}
