import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension AgentInboxService {
    @discardableResult
    func openTask(threadID: String, title: String, instructions: String, eventIDs: [String], now: Date = .now) throws
        -> AgentTaskRecord {
        try dbQueue.write {
            try Self.openTask(
                agentID: agentID, threadID: threadID, title: title, instructions: instructions, eventIDs: eventIDs, now: now, in: $0
            )
        }
    }

    @discardableResult
    static func openTask(
        agentID: String,
        threadID: String,
        title: String,
        instructions: String,
        eventIDs: [String],
        now: Date = .now,
        in db: Database
    ) throws -> AgentTaskRecord {
        let task = AgentTaskRecord(
            id: UUID.v7().uuidString, agentID: agentID, title: String(title.prefix(Self.titleLimit)),
            instructions: String(instructions.prefix(Self.bodyLimit)), threadID: threadID, status: "active", createdAt: now, updatedAt: now
        )
        try task.insert(db)
        try Self.process(eventIDs, agentID: agentID, taskID: task.id, now: now, in: db)
        return task
    }

    /// The agent sent more to one of its Tasks' threads: the events go to it, and a finished Task is in progress again.
    func continueTask(threadID: String, eventIDs: [String], now: Date = .now) throws {
        try dbQueue.write { try Self.continueTask(agentID: agentID, threadID: threadID, eventIDs: eventIDs, now: now, in: $0) }
    }

    static func continueTask(agentID: String, threadID: String, eventIDs: [String], now: Date = .now, in db: Database) throws {
        guard let task = try AgentTaskRecord.fetchOne(
            db, sql: "SELECT * FROM agent_tasks WHERE threadID=? AND agentID=?", arguments: [threadID, agentID]
        ) else {
            try process(eventIDs, agentID: agentID, taskID: nil, now: now, in: db)
            return
        }
        try db.execute(
            sql: "UPDATE agent_tasks SET status='active', updatedAt=?, settleRequestedAt=NULL, settleRequestID=NULL WHERE id=?",
            arguments: [now, task.id]
        )
        try Self.process(eventIDs, agentID: agentID, taskID: task.id, now: now, in: db)
    }

    /// Ends a Task without requiring its thread to still exist.
    func finishTask(taskID: String, status: String, now: Date = .now) throws {
        guard ["done", "dismissed"].contains(status) else { throw Failure(message: "Finish a task as done or dismissed.") }
        try dbQueue.write { db in
            try db.execute(
                sql: "UPDATE agent_tasks SET status=?, updatedAt=?, settleRequestedAt=?, settleRequestID=? WHERE id=?",
                arguments: [status, now, now, UUID.v7().uuidString, taskID]
            )
            guard db.changesCount > 0 else { throw Failure(message: "Task not found.") }
        }
    }

    func finishTask(threadID: String, status: String, now: Date = .now) throws {
        guard let task = try task(threadID: threadID), task.agentID == agentID else { throw Failure(message: "That thread is not a task.") }
        try finishTask(taskID: task.id, status: status, now: now)
    }

    /// Retain undecided signals, including future ones; task history outlives its handled events.
    func cleanEvents(now: Date = .now) throws {
        try dbQueue.write { db in
            try AgentEventDelivery.retireDiscardedBatches(now: now, in: db)
            try db.execute(sql: "DELETE FROM agent_event_inbox WHERE handledAt<?", arguments: [now.addingTimeInterval(-30 * 86400)])
        }
    }

    /// Events that need nothing more: noise, or ones already handled.
    func close(eventIDs: [String]) throws {
        try dbQueue.write { db in
            let now = Date.now
            for id in eventIDs {
                try db.execute(sql: """
                UPDATE agent_event_inbox SET handledAt=?, taskID=NULL
                WHERE id=(SELECT id FROM \(AgentEventDelivery.readyEvents) WHERE id=? AND agentID=?)
                """, arguments: [now, AgentEventDelivery.transcriptCutoff(now), id, agentID])
            }
        }
    }

    func task(_ id: String) throws -> AgentTaskRecord? {
        try dbQueue.read { try AgentTaskRecord.fetchOne($0, key: id) }
    }

    func task(threadID: String) throws -> AgentTaskRecord? {
        try dbQueue.read {
            try AgentTaskRecord.fetchOne($0, sql: "SELECT * FROM agent_tasks WHERE threadID=?", arguments: [threadID])
        }
    }

    /// The agent's open Tasks and the visible range of its finished Tasks, in one snapshot.
    func tasks(limit: Int = 30) throws -> (active: [AgentTaskRecord], finished: [AgentTaskRecord]) {
        try dbQueue.read { db in
            try (
                AgentTaskRecord.fetchAll(db, sql: """
                SELECT * FROM agent_tasks WHERE agentID=? AND status='active' ORDER BY updatedAt DESC, id DESC
                """, arguments: [agentID]),
                AgentTaskRecord.fetchAll(db, sql: """
                SELECT * FROM agent_tasks WHERE agentID=? AND status<>'active' ORDER BY updatedAt DESC, id DESC LIMIT ?
                """, arguments: [agentID, limit])
            )
        }
    }

    /// The agent's current thread, made the first time it is needed.
    static func thread(agentID: String, now: Date, in db: Database) throws -> String {
        guard var agent = try AgentRecord.fetchOne(db, key: agentID) else { throw Failure(message: "Agent not found.") }
        if let id = agent.threadID { return id }
        let thread = ChatThreadRecord(
            id: UUID.v7().uuidString, accountID: AppAccount.key, title: agent.name, createdAt: now, updatedAt: now, agentID: agentID
        )
        try thread.insert(db)
        agent.threadID = thread.id
        agent.updatedAt = now
        try agent.update(db)
        return thread.id
    }

    // MARK: - Items

    /// What the side panel shows of one agent's inbox, read in one snapshot so the panel can observe it.
    struct PanelSnapshot: Equatable, Sendable {
        package var items: [AgentItemRecord]
        /// Each Task's Thread, by Task, for the Items that belong to one.
        package var taskThreads: [String: String]
        package init(items: [AgentItemRecord], taskThreads: [String: String]) { self.items = items
            self.taskThreads = taskThreads
        }
    }

}
