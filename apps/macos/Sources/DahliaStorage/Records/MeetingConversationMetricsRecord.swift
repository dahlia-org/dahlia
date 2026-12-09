import DahliaFoundation
import Foundation
import GRDB

extension MeetingConversationMetricsRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "meeting_conversation_metrics"
}
