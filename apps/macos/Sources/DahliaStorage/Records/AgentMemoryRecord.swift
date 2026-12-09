import DahliaFoundation
import Foundation
import GRDB

extension AgentMemoryRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_memories"
}
