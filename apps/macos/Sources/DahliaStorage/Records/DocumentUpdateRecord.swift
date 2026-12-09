import DahliaFoundation
import Foundation
import GRDB

extension DocumentUpdateRecord: FetchableRecord, MutablePersistableRecord {
    package static let databaseTableName = "document_updates"
    package mutating func didInsert(_ inserted: InsertionSuccess) { id = inserted.rowID }
}
