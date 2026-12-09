import DahliaFoundation
import Foundation
import GRDB

extension MeetingNoteRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "notes"
}
