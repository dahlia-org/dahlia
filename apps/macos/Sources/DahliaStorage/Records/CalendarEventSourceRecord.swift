import DahliaFoundation
import Foundation
import GRDB

extension CalendarEventSourceRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "calendar_event_sources"
}
