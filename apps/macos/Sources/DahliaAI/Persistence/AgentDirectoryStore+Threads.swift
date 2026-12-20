import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

struct ScopedWorker: Equatable, Sendable {
    let agentID: String
    let scope: AgentSettings.WorkspaceScope
}

extension AgentRecord {
    var scopedWorker: ScopedWorker? {
        settings.workspaceScope.map { ScopedWorker(agentID: id, scope: $0) }
    }
}

package extension AgentDirectoryStore {
    func agent(currentThread threadID: String) throws -> AgentRecord? {
        try database.read { try AgentRecord.fetchOne($0, sql: "SELECT * FROM agents WHERE threadID=?", arguments: [threadID]) }
    }

    func workerAgent(_ threadID: String) throws -> AgentRecord? {
        try database.read { try Self.workerAgent(threadID, in: $0) }
    }

    internal static func workerAgent(_ threadID: String, in db: Database) throws -> AgentRecord? {
        try AgentRecord.fetchOne(db, sql: """
        WITH RECURSIVE up(id, parentThreadID, agentID) AS (
            SELECT id, parentThreadID, agentID FROM chat_threads WHERE id=?
            UNION SELECT t.id, t.parentThreadID, t.agentID FROM chat_threads t JOIN up ON t.id=up.parentThreadID
        )
        SELECT a.* FROM up LEFT JOIN agent_tasks k ON k.threadID=up.id
        JOIN agents a ON a.id=k.agentID OR (up.parentThreadID IS NOT NULL AND a.id=up.agentID) LIMIT 1
        """, arguments: [threadID])
    }

    func agent(ofThread threadID: String) throws -> AgentRecord? {
        try database.read {
            try AgentRecord.fetchOne(
                $0, sql: "SELECT a.* FROM agents a JOIN chat_threads t ON t.agentID=a.id WHERE t.id=?", arguments: [threadID]
            )
        }
    }

    func workerApprovalMethod(requester: String, thread threadID: String) throws -> ChatApprovalMethod? {
        try database.read { try Self.workerApprovalMethod(requester: requester, thread: threadID, in: $0) }
    }

    static func workerApprovalMethod(requester: String, thread threadID: String, in db: Database) throws -> ChatApprovalMethod? {
        let agent = try AgentRecord.fetchOne(db, sql: """
        SELECT a.* FROM agents a JOIN agent_tasks t ON t.agentID=a.id WHERE a.threadID=? AND t.threadID=?
        """, arguments: [requester, threadID])
        return agent?.settings.workerApprovalMethod
    }

    static func isBotThread(_ threadID: String, in db: any ReadDatabase) -> Bool {
        (try? db.read {
            try Bool.fetchOne($0, sql: "SELECT agentID IS NOT NULL FROM chat_threads WHERE id=?", arguments: [threadID])
        }) == true
    }

    static func isRetiredBotThread(_ threadID: String, in db: any ReadDatabase) -> Bool {
        (try? db.read {
            try Bool.fetchOne($0, sql: """
            SELECT EXISTS(SELECT 1 FROM chat_threads t WHERE t.id=? AND t.agentID IS NOT NULL AND t.parentThreadID IS NULL
                AND NOT EXISTS(SELECT 1 FROM agents a WHERE a.threadID=t.id))
            """, arguments: [threadID])
        }) == true
    }

    func currentThread(agentID: String) throws -> String {
        try database.write { try AgentInboxService.thread(agentID: agentID, now: .now, in: $0) }
    }

    func currentThreadIDs() async throws -> [String] {
        try await database.read { try String.fetchAll($0, sql: "SELECT threadID FROM agents WHERE threadID IS NOT NULL") }
    }

    func orderedAgents() throws -> [AgentRecord] {
        try database.read { try AgentRecord.order(Column("createdAt"), Column("id")).fetchAll($0) }
    }
}
