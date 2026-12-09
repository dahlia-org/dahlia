import DahliaFoundation
import Foundation
import GRDB

extension MeetingTagRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "meeting_tags"
}
