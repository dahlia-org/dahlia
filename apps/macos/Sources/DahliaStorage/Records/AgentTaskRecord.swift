import DahliaFoundation
import Foundation
import GRDB

extension AgentTaskRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_tasks"
}
