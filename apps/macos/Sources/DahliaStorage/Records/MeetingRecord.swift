import DahliaFoundation
import Foundation
import GRDB

extension MeetingRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "meetings"
}
