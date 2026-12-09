import DahliaFoundation
import Foundation
import GRDB

extension AgentLearningChangeRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "agent_learning_changes"
}
