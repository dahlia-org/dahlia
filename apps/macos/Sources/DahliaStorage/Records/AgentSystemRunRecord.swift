import DahliaFoundation
import Foundation
import GRDB

extension AgentSystemRunRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_system_runs"
    /// Keeps the newest run of each task: the Curator's interval is measured from it.
    package static func deleteExpired(_ db: Database, before cutoff: Date) throws {
        try db.execute(sql: """
        DELETE FROM agent_system_runs WHERE startedAt < ? AND status <> 'running' AND id NOT IN (
            SELECT id FROM (SELECT id, ROW_NUMBER() OVER (PARTITION BY accountID, task ORDER BY startedAt DESC, id DESC) AS n
            FROM agent_system_runs) WHERE n = 1
        )
        """, arguments: [cutoff])
    }

}
