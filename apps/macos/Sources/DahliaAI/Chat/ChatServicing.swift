import DahliaDomain
import DahliaFoundation
import Foundation

package protocol ChatServicing: Sendable {
    var modelChanges: RevisionSignal { get }
    var providerDirectory: ProviderAccountDirectory { get }
    func relatedThreads(parentThreadID: String) async throws -> [ChatThreadSummary]
    func attach(threadID: String) async throws -> ChatTurnHandle?
    func observeThreads() async -> AsyncStream<[ChatRuntimeState]>
    func reauthenticateProvider(_ providerID: String, openURL: @escaping @Sendable (URL) async -> Bool) async throws -> Bool
    func models(forceRefresh: Bool) async throws -> [AIModel]
    func commands(threadID: String?) async throws -> [ChatSlashCommand]
    func listThreads(cursor: String?) async throws -> ChatThreadPage
    /// The threads the user settled, newest first.
    func listSettledThreads(cursor: String?) async throws -> ChatThreadPage
    /// How many top-level threads are active and settled, for the sidebar's section counts.
    func threadCounts() async throws -> (active: Int, settled: Int)
    func setThreadSettled(id: String, settled: Bool) async throws
    func markThreadSeen(id: String, through seq: Int64) async throws
    func loadThread(id: String) async throws -> ChatThread
    func loadEarlierMessages(threadID: String, cursor: String) async throws -> ChatMessagePage
    func resumeThread(id: String) async throws -> ChatThread
    func startThread(model: String?, effort: String) async throws -> ChatThread
    func acquireThreadLease(threadID: String) async -> UUID
    func releaseThreadLease(threadID: String, leaseID: UUID) async
    func setThreadName(threadID: String, name: String) async
    func send(
        threadID: String,
        inputs: [AgentInput],
        model: String?,
        effort: String
    ) async throws -> AsyncThrowingStream<ChatTurnEvent, any Error>
    func beginTurn(
        threadID: String,
        inputs: [AgentInput],
        model: String?,
        effort: String,
        approvalMethod: ChatApprovalMethod,
        // Set by `/clear`: the thread continues, but Pi starts this turn in a new session without earlier messages.
        startsFreshSession: Bool
    ) async throws -> ChatTurnHandle
    func updateApprovalMethod(
        threadID: String,
        approvalMethod: ChatApprovalMethod
    ) async throws -> ChatApprovalMethod
    func decideApproval(turnID: UUID, id: String, decision: ChatApprovalDecision) async throws
    func respondToUserInput(turnID: UUID, id: String, answer: String) async throws
    func stopTurn(_ turnID: UUID) async
    func respondToApproval(id: String, decision: ChatApprovalDecision) async
    func steer(threadID: String, turnID: String, inputs: [AgentInput]) async throws
    func interrupt(threadID: String, turnID: String) async
    func interruptActiveTurn(threadID: String, turnID: String?) async
    func unsubscribe(threadID: String) async
}

package extension ChatServicing {
    func reauthenticateProvider(_: String, openURL _: @escaping @Sendable (URL) async -> Bool) async throws -> Bool { false }

    var providerDirectory: ProviderAccountDirectory { ProviderAccountDirectory() }
    func markThreadSeen(id _: String, through _: Int64) async throws {}
    func listSettledThreads(cursor _: String?) async throws -> ChatThreadPage {
        ChatThreadPage(threads: [], nextCursor: nil)
    }

    func threadCounts() async throws -> (active: Int, settled: Int) { (0, 0) }

    func setThreadSettled(id _: String, settled _: Bool) async throws {}
    func relatedThreads(parentThreadID _: String) async throws -> [ChatThreadSummary] { [] }
    func attach(threadID _: String) async throws -> ChatTurnHandle? { nil }
    func observeThreads() async -> AsyncStream<[ChatRuntimeState]> { AsyncStream { $0.finish() } }

    func loadEarlierMessages(threadID _: String, cursor _: String) async throws -> ChatMessagePage {
        ChatMessagePage(messages: [], earlierCursor: nil)
    }

    func commands(threadID _: String?) async throws -> [ChatSlashCommand] { [] }

    func beginTurn(
        threadID: String,
        inputs: [AgentInput],
        model: String?,
        effort: String,
        approvalMethod: ChatApprovalMethod,
        startsFreshSession _: Bool
    ) async throws -> ChatTurnHandle {
        let events = try await send(
            threadID: threadID,
            inputs: inputs,
            model: model,
            effort: effort
        )
        return ChatTurnHandle(
            id: UUID.v7(),
            events: events,
            approvalMethod: approvalMethod
        )
    }

    func acquireThreadLease(threadID _: String) async -> UUID {
        UUID.v7()
    }

    func releaseThreadLease(threadID: String, leaseID _: UUID) async {
        await unsubscribe(threadID: threadID)
    }

    func updateApprovalMethod(
        threadID _: String,
        approvalMethod: ChatApprovalMethod
    ) async throws -> ChatApprovalMethod {
        approvalMethod
    }

    func decideApproval(turnID _: UUID, id: String, decision: ChatApprovalDecision) async throws {
        await respondToApproval(id: id, decision: decision)
    }

    func respondToUserInput(turnID _: UUID, id _: String, answer _: String) async throws {
        throw PiRuntimeError.invalidProtocolResponse
    }

    func stopTurn(_: UUID) async {}

    func interruptActiveTurn(threadID: String, turnID: String?) async {
        guard let turnID else { return }
        await interrupt(threadID: threadID, turnID: turnID)
    }
}
