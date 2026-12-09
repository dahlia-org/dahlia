import DahliaFoundation
import Foundation
import GRDB

extension DocumentRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "documents"
    package static func notes(in db: Database, meetingID: UUID) throws -> Self? {
        try filter(Column("meetingId") == meetingID).filter(Column("kind") == "notes").fetchOne(db)
    }
}
