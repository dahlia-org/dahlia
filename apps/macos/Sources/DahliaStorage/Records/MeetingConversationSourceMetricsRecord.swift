import DahliaFoundation
import Foundation
import GRDB

extension MeetingConversationSourceMetricsRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "meeting_conversation_source_metrics"
}
