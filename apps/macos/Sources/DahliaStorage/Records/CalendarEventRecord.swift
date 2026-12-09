import DahliaFoundation
import Foundation
import GRDB

extension CalendarEventRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "calendar_events"
}
