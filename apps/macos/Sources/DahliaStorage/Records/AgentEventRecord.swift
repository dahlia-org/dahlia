import DahliaFoundation
import Foundation
import GRDB

extension AgentEventRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_event_inbox"
}
