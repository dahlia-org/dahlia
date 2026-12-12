import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Agent identity and its links to conversations are committed together here.
package struct AgentDirectoryStore: Sendable {
    let database: any WriteDatabase

    package init(database: any WriteDatabase) { self.database = database }

    package func all() async throws -> [AgentRecord] {
        try await database.read { try AgentRecord.fetchAll($0) }
    }

    package func directories() async throws -> Set<String> {
        try await database.read { try Set(String.fetchAll($0, sql: "SELECT directory FROM agents")) }
    }

    package func agent(_ id: String) throws -> AgentRecord {
        guard let agent = try database.read({ try AgentRecord.fetchOne($0, key: id) }) else {
            throw AgentInboxService.Failure(message: "Agent not found.")
        }
        return agent
    }

    package func insert(_ agent: AgentRecord, sources: [AgentSourcePreset] = []) async throws {
        try await database.write { db in
            try agent.insert(db)
            for preset in sources {
                let source = preset.source(for: agent)
                try AgentInboxService.validateSource(source)
                try source.insert(db)
            }
        }
    }

    package func update(_ id: String, name: String, avatar: String, color: String, now: Date) async throws -> AgentRecord {
        try await database.write { db in
            guard var agent = try AgentRecord.fetchOne(db, key: id) else { throw AgentInboxService.Failure(message: "Agent not found.") }
            agent.name = name
            agent.avatar = avatar
            agent.color = color
            agent.updatedAt = now
            try agent.update(db)
            if let threadID = agent.threadID {
                try db.execute(sql: "UPDATE chat_threads SET title=? WHERE id=?", arguments: [name, threadID])
            }
            return agent
        }
    }

    package func updateSettings(_ id: String, _ update: (inout AgentSettings) throws -> Void) throws {
        try database.write { db in
            guard var agent = try AgentRecord.fetchOne(db, key: id) else { throw AgentInboxService.Failure(message: "Agent not found.") }
            try update(&agent.settings)
            agent.updatedAt = .now
            try agent.update(db, columns: ["settingsJSON", "updatedAt"])
        }
    }

    package func delete(_ id: String, agent: AgentRecord) async throws {
        try await database.write { db in
            if let threadID = agent.threadID {
                // Keep requester ancestry for recording and approval rules; only result delivery stops.
                try db.execute(
                    sql: "UPDATE chat_runs SET suppressAutomaticNotification=1 WHERE requestedByThreadID=?",
                    arguments: [threadID]
                )
            }
            try db.execute(sql: "DELETE FROM chat_threads WHERE id IN (SELECT id FROM agent_event_sources WHERE agentID=?)", arguments: [id])
            _ = try AgentRecord.deleteOne(db, key: id)
        }
    }

    package struct Summary: Sendable, Equatable, Identifiable {
        package var agent: AgentRecord
        package var updatedAt: Date?
        package var preview: String?
        package var id: String { agent.id }
    }

    package func summaries() throws -> [Summary] {
        try database.read { db in
            try AgentRecord.fetchAll(db, sql: "SELECT * FROM agents ORDER BY createdAt, id").map { agent in
                var summary = Summary(agent: agent)
                guard let threadID = agent.threadID, let thread = try ChatThreadRecord.fetchOne(db, key: threadID) else { return summary }
                summary.updatedAt = thread.updatedAt
                summary.preview = try String.fetchOne(db, sql: """
                SELECT json_extract(data,'$.content') FROM chat_items WHERE threadID=? AND \(ChatItemRecord.messagePredicate())
                    AND json_extract(data,'$.content')<>'' ORDER BY seq DESC LIMIT 1
                """, arguments: [threadID])
                return summary
            }
        }
    }

    package func queueNotice(_ agentID: String, now: Date) throws -> Bool {
        try database.write { db in
            let threadID = try AgentInboxService.thread(agentID: agentID, now: now, in: db)
            guard try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM chat_runs WHERE threadID=? AND origin='bot' AND status IN ('queued','running','waitingForUser'))
            """, arguments: [threadID]) == false, let thread = try ChatThreadRecord.fetchOne(db, key: threadID),
            let agent = try AgentRecord.fetchOne(db, key: agentID) else { return false }
            let id = UUID.v7()
            let choice = agent.settings.unattendedChoice
            var run = ChatRunRecord(
                id: id, threadID: threadID, rootRunID: id, status: "queued", input: "",
                model: choice?.model ?? thread.model, effort: choice?.effort ?? thread.reasoningEffort ?? "medium",
                approvalMethod: ChatApprovalMethod.ask.rawValue, createdAt: now
            )
            run.origin = "bot"
            run.profile = "bot"
            try run.insert(db)
            return true
        }
    }

    package func intakeThread(sourceID: String, now: Date = .now) throws -> String {
        try database.write { db in
            guard let source = try AgentSourceRecord.fetchOne(db, key: sourceID) else {
                throw AgentInboxService.Failure(message: "Source not found.")
            }
            return try AgentInboxService.intakeThread(source, now: now, in: db)
        }
    }

    /// Terminal state survives cancellation of the task that owned the intake.
    package func finishIntake(_ run: AgentSystemRunRecord) throws {
        try database.write { try run.update($0) }
    }

    package func inbox(_ agentID: String = "") -> AgentInboxService {
        AgentInboxService(dbQueue: database, agentID: agentID)
    }

    package func beginIntakeRun(_ run: AgentSystemRunRecord) throws {
        try database.write { try run.insert($0) }
    }

    package func run(id: UUID) throws -> ChatRunRecord? {
        try database.read { try ChatRunRecord.fetchOne($0, key: id) }
    }

    package func interruptQueuedRuns(threadID: String) throws {
        try database.write { db in
            try db.execute(sql: """
            UPDATE chat_runs SET status = 'interrupted' WHERE status = 'queued'
                AND threadID IN (SELECT id FROM chat_threads WHERE accountID = ?) AND threadID = ?
            """, arguments: [AppAccount.key, threadID])
        }
    }

}
