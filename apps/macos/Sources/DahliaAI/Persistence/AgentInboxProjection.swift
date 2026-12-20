import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Bounded notification reads shared by the sidebar count and the unified inbox.
package enum AgentInboxProjection {
    /// Open notifications and their senders, read in one consistent snapshot.
    package struct Snapshot: Equatable, Sendable {
        package var items: [AgentItemRecord]
        package var agents: [String: AgentRecord] = [:]
        /// Each Task's Thread, by Task, for the Items that belong to one.
        package var taskThreads: [String: String]
        package init(items: [AgentItemRecord], taskThreads: [String: String]) { self.items = items
            self.taskThreads = taskThreads
        }
    }

    /// Indexed and bounded reads only: with the single-connection fallback, an observation fetches on the writer.
    static func agentSnapshot(agentID: String, limit: Int, in db: Database) throws -> Snapshot {
        let items = try AgentInboxService.openItems(agentID: agentID, limit: limit, in: db)
        let threads = try Dictionary(uniqueKeysWithValues: Row.fetchAll(db, sql: """
        SELECT id, threadID FROM agent_tasks WHERE threadID IS NOT NULL AND id IN (
            SELECT taskID FROM agent_user_inbox WHERE agentID=? AND status='open'
            ORDER BY createdAt DESC, id DESC LIMIT ?
        )
        """, arguments: [agentID, limit]).map { ($0["id"] as String, $0["threadID"] as String) })
        return Snapshot(items: items, taskThreads: threads)
    }

    /// Each agent's open Item count, for the sidebar's rows.
    static func openItemCounts(in db: Database) throws -> [String: Int] {
        try Dictionary(uniqueKeysWithValues: Row.fetchAll(
            db, sql: """
            SELECT id, (SELECT COUNT(*) FROM agent_user_inbox WHERE agentID=agents.id AND status='open') AS count FROM agents
            """
        ).map { ($0["id"], $0["count"]) })
    }

    /// Each agent uses its existing index and page bound; merging never materializes the full inbox.
    static func inboxSnapshot(limit: Int, in db: Database) throws -> Snapshot {
        var result = Snapshot(items: [], taskThreads: [:])
        for agent in try AgentRecord.fetchAll(db) {
            let page = try agentSnapshot(agentID: agent.id, limit: limit, in: db)
            result.agents[agent.id] = agent
            result.taskThreads.merge(page.taskThreads) { _, new in new }
            result.items = Array((result.items + page.items).sorted {
                $0.createdAt == $1.createdAt ? $0.id > $1.id : $0.createdAt > $1.createdAt
            }.prefix(limit))
        }
        let tasks = Set(result.items.compactMap(\.taskID))
        result.taskThreads = result.taskThreads.filter { tasks.contains($0.key) }
        return result
    }

}
