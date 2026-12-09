import DahliaFoundation
import Foundation
import GRDB

extension AgentSourceRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_event_sources"
}
