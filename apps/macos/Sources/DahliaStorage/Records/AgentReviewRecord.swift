import DahliaFoundation
import Foundation
import GRDB

extension AgentReviewRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_reviews"
}
