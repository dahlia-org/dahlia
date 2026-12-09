import DahliaFoundation
import Foundation
import GRDB

extension AgentTimerRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_timers"
}
