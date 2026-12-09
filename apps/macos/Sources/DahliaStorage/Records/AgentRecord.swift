import DahliaFoundation
import Foundation
import GRDB

extension AgentRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agents"
}
