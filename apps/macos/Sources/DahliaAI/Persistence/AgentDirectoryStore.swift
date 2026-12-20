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

    @discardableResult
    package func insert(_ agent: AgentRecord, sources: [AgentSourcePreset] = [], timers: [AgentTimerPreset] = []) async throws -> AgentRecord {
        try await database.write { db in
            if let scope = agent.settings.workspaceScope, let workspaceID = scope.workspaceID {
                guard try WorkspaceRecord.fetchOne(db, key: workspaceID) != nil else {
                    throw AgentInboxService.Failure(message: L10n.agentAnalysisInvalid)
                }
                for other in try AgentRecord.fetchAll(db).compactMap(\.settings.workspaceScope) {
                    let sameFolder = AgentDirectoryName.workspaceKey(scope.workspaceFolder) == AgentDirectoryName.workspaceKey(other.workspaceFolder)
                    guard sameFolder == (scope.workspaceID == other.workspaceID) else {
                        throw AgentInboxService.Failure(message: L10n.agentAnalysisConflict)
                    }
                }
            }
            try agent.insert(db)
            for preset in timers {
                try preset.timer(agentID: agent.id, now: agent.createdAt).insert(db)
            }
            for preset in sources {
                let source = preset.source(for: agent)
                try AgentInboxService.validateSource(source)
                try source.insert(db)
            }
            let threadID = try AgentInboxService.thread(agentID: agent.id, now: agent.createdAt, in: db)
            _ = try Self.queueAgentRun(threadID: threadID, origin: "introduction", now: agent.createdAt, in: db)
            var created = agent
            created.threadID = threadID
            return created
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

    private static let workers = """
    WITH RECURSIVE workers(id) AS (
        SELECT threadID FROM agent_tasks WHERE agentID=?1
        UNION SELECT id FROM chat_threads WHERE ?2 AND parentThreadID IN (SELECT threadID FROM agents WHERE id=?1)
        UNION SELECT t.id FROM chat_threads t JOIN workers w ON t.parentThreadID=w.id
    )
    """

    func validateDeletion(_ agent: AgentRecord, deletingHome: Bool) throws {
        try database.read { try Self.requireIdleWorkers(agent, deletingHome: deletingHome, in: $0) }
    }

    private static func requireIdleWorkers(_ agent: AgentRecord, deletingHome: Bool, in db: Database) throws {
        guard deletingHome || agent.settings.workspaceScope != nil else { return }
        if try Bool.fetchOne(db, sql: workers + """
        SELECT EXISTS(SELECT 1 FROM chat_runs JOIN workers ON chat_runs.threadID=workers.id
            WHERE status IN ('queued','running','waitingForUser'))
        """, arguments: [agent.id, deletingHome]) == true {
            throw AgentInboxService.Failure(message: L10n.agentWorkersBusy)
        }
    }

    package func delete(_ id: String, agent: AgentRecord, deletingHome: Bool = false) async throws {
        try await database.write { db in
            try Self.requireIdleWorkers(agent, deletingHome: deletingHome, in: db)
            // Task rows carry the worker's scope. Never detach queued or running work into a regular chat.
            if agent.settings.workspaceScope != nil {
                // A result must not wake a former Task as an ordinary chat after its owner disappears.
                try db.execute(
                    sql: Self.workers + " UPDATE chat_runs SET suppressAutomaticNotification=1 WHERE requestedByThreadID IN workers",
                    arguments: [id, false]
                )
            }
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
            """, arguments: [threadID]) == false else { return false }
            _ = try Self.queueAgentRun(threadID: threadID, origin: "bot", now: now, in: db)
            return true
        }
    }

    func scheduleStatuses(_ events: [AgentEventRecord]) throws -> [String: String] {
        let ids = events.compactMap { event in
            event.sourceID == nil && event.key?.hasPrefix("timer:") == true ? UUID(uuidString: event.id) : nil
        }
        guard !ids.isEmpty else { return [:] }
        return try database.read { db in
            let rows = try Row.fetchAll(db, ChatRunRecord.filter(keys: ids).filter(sql: "origin='schedule'").select(Column("id"), Column("status")))
            return Dictionary(uniqueKeysWithValues: rows.map { (($0["id"] as UUID).uuidString, $0["status"] as String) })
        }
    }

    func hasQueuedAgentPrompts() throws -> Bool {
        try database.read {
            try Bool.fetchOne($0, sql: """
            SELECT EXISTS(SELECT 1 FROM chat_runs WHERE origin IN ('schedule','introduction') AND status='queued')
            """) == true
        }
    }

    static func queueAgentRun(threadID: String, origin: String, prompt: String = "", now: Date, in db: Database) throws -> UUID {
        guard let thread = try ChatThreadRecord.fetchOne(db, key: threadID),
              let agent = try AgentRecord.fetchOne(db, sql: "SELECT * FROM agents WHERE threadID=?", arguments: [threadID])
        else { throw PiRuntimeError.invalidProtocolResponse }
        let id = UUID.v7()
        let choice = agent.settings.unattendedChoice
        var run = ChatRunRecord(
            id: id, threadID: threadID, rootRunID: id, status: "queued", input: prompt,
            model: choice?.model ?? thread.model, effort: choice?.effort ?? thread.reasoningEffort ?? "medium",
            approvalMethod: ChatApprovalMethod.ask.rawValue, createdAt: now
        )
        run.origin = origin
        run.profile = "bot"
        try run.insert(db)
        return id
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
