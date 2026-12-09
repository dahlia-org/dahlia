import DahliaFoundation
import Foundation
import GRDB

extension RecordingArchiveRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "recording_archives"

    package static func isAvailable(sessionId: UUID, in db: Database) throws -> Bool {
        guard let archive = try fetchOne(db, key: sessionId) else { return false }
        return archive.state == "saved" && archive.preparedJSON != "{}"
    }
}
