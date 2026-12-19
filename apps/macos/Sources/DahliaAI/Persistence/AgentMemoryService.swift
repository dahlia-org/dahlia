import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Read-only import of pre-MEMORY.md notes, and the retained skill change history.
package struct AgentMemoryService: Sendable {
    package let dbQueue: any WriteDatabase

    package init(dbQueue: any WriteDatabase) { self.dbQueue = dbQueue }

    package func entries(account: String, agent: String) throws -> [AgentMemoryRecord] {
        try dbQueue.read {
            try AgentMemoryRecord.fetchAll(
                $0, sql: "SELECT * FROM agent_memories WHERE accountID=? AND agentID=? ORDER BY position,createdAt,id",
                arguments: [account, agent]
            )
        }
    }

    package func changes(account: String, agent: String? = nil) throws -> [AgentLearningChangeRecord] {
        try dbQueue.read {
            try AgentLearningChangeRecord.fetchAll(
                $0,
                sql: """
                SELECT * FROM agent_learning_changes WHERE accountID=? AND agentID IS ? AND kind='skill' AND (status='pending' OR id IN
                    (SELECT id FROM agent_learning_changes WHERE accountID=? AND agentID IS ? AND kind='skill' AND status<>'pending'
                        ORDER BY createdAt DESC,id DESC LIMIT 100))
                ORDER BY createdAt DESC,id DESC
                """,
                arguments: [account, agent, account, agent]
            )
        }
    }

}
