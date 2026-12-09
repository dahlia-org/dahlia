import DahliaFoundation
import Foundation
import GRDB

extension AgentItemRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_user_inbox"
}
