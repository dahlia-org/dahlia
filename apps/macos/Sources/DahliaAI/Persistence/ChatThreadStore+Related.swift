import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension ChatThreadStore {
    func relatedThreads(parentThreadID: String, accountID: String) async throws -> [ChatThreadSummary] {
        try await dbQueue.read { db in
            try ChatThreadRecord.fetchAll(db, sql: """
            SELECT * FROM chat_threads WHERE accountID = ? AND (parentThreadID = ? OR id IN (
                SELECT threadID FROM chat_runs WHERE requestedByThreadID = ?))
            ORDER BY updatedAt DESC LIMIT 100
            """, arguments: [accountID, parentThreadID, parentThreadID]).map { thread in
                let request = try ChatRunRecord.fetchOne(db, sql: """
                SELECT * FROM chat_runs WHERE threadID = ? AND requestedByThreadID = ?
                ORDER BY createdAt, id LIMIT 1
                """, arguments: [thread.id, parentThreadID])
                let source: Row? = if request?.requestedByRunID == nil {
                    try Row.fetchOne(db, sql: """
                    SELECT id, runID FROM chat_items WHERE threadID = ? AND createdAt <= ?
                    AND \(ChatItemRecord.messagePredicate()) ORDER BY seq DESC LIMIT 1
                    """, arguments: [parentThreadID, request?.createdAt ?? thread.createdAt])
                } else {
                    nil
                }
                let sourceRunID: UUID? = request?.requestedByRunID ?? source?["runID"]
                let requestMessageID = try UUID.fetchOne(db, sql: """
                SELECT id FROM chat_items WHERE threadID = ? AND runID = ?
                AND \(ChatItemRecord.messagePredicate()) ORDER BY seq LIMIT 1
                """, arguments: [parentThreadID, sourceRunID]) ?? source?["id"]
                let latestRun = try Self.latestRun(threadID: thread.id, in: db)
                return try ChatThreadSummary(
                    id: thread.id,
                    title: thread.title,
                    updatedAt: thread.updatedAt,
                    parentThreadID: thread.parentThreadID,
                    status: latestRun?.status ?? thread.status,
                    firstMessage: Self.firstMessagePreview(threadID: thread.id, in: db),
                    model: thread.model,
                    requestMessageID: requestMessageID?.uuidString.lowercased(),
                    requestRunID: sourceRunID,
                    startedAt: latestRun?.startedAt,
                    completedAt: latestRun?.completedAt
                )
            }
        }
    }

    func queuedRuns() throws -> [ChatRunRecord] {
        try dbQueue.read { db in
            try ChatRunRecord.fetchAll(db, sql: "SELECT * FROM chat_runs WHERE status = 'queued' ORDER BY \(Self.runOrderSQL()) LIMIT 100")
        }
    }

    func threadRecord(id: String) throws -> ChatThreadRecord? {
        try dbQueue.read { try ChatThreadRecord.fetchOne($0, key: id) }
    }

    func resultRequesters(accountID: String) async throws -> [String] {
        try await dbQueue.read { db in
            try String.fetchAll(db, sql: """
            SELECT DISTINCT r.requestedByThreadID FROM chat_runs r JOIN chat_threads t ON t.id = r.requestedByThreadID
            WHERE t.accountID = ? AND r.resultDeliveredAt IS NULL
                AND r.status IN ('completed', 'interrupted', 'failed', 'waitingForUser')
            """, arguments: [accountID])
        }
    }

    internal func validateWorkerTarget(_ target: String, requesterID: String) throws {
        try dbQueue.read { try Self.validateWorkerTarget(target, requesterID: requesterID, in: $0) }
    }

    /// A manually resumed Task still belongs to its agent through agent_tasks, even with no requester on its current run.
    internal static func validateWorkerTarget(_ target: String, requesterID: String, in db: Database) throws {
        if let id = try ChatThreadRecord.fetchOne(db, key: requesterID)?.agentID {
            guard let agent = try AgentRecord.fetchOne(db, key: id), agent.threadID == requesterID else { throw CancellationError() }
            let definition = agent.settings.definition
            guard agent.settings.workspaceScope != nil || definition?.tools.allowed != nil || !(definition?.tools.denied ?? []).isEmpty
            else { return }
            guard try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM agent_tasks WHERE agentID=? AND threadID=?
                UNION ALL SELECT 1 FROM chat_threads WHERE agentID=? AND id=? AND parentThreadID=?)
            """, arguments: [id, target, id, target, requesterID]) == true
            else { throw AgentInboxService.Failure(message: L10n.agentWorkerScope) }
        } else if let owner = try AgentDirectoryStore.workerAgent(requesterID, in: db)?.scopedWorker,
                  try AgentDirectoryStore.workerAgent(target, in: db)?.scopedWorker != owner {
            throw AgentInboxService.Failure(message: L10n.agentWorkerScope)
        }
    }

    func enqueueWorkerRun(
        _ run: ChatRunRecord, requesterID: String, handoff: AgentTaskHandoff? = nil
    ) throws -> ChatRunRecord {
        try enqueueRun(run) { db in
            try handoff?.apply(threadID: run.threadID, in: db)
            try Self.validateWorkerTarget(run.threadID, requesterID: requesterID, in: db)
            // Resolve the policy after the handoff creates its Task, in the same transaction.
            if let worker = try AgentDirectoryStore.workerApprovalMethod(requester: requesterID, thread: run.threadID, in: db) {
                try db.execute(sql: "UPDATE chat_runs SET approvalMethod=? WHERE id=?", arguments: [worker.rawValue, run.id])
            }
        }
    }
}
