import DahliaFoundation
import Foundation
import GRDB

extension MeetingArtifactRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "meeting_artifacts"

    package static func createTable(in db: Database) throws {
        try db.create(table: databaseTableName) { table in
            table.column("meetingId", .blob).notNull().references("meetings", column: "id", onDelete: .cascade)
            table.column("artifactId", .blob).notNull().indexed().references("artifacts", column: "id", onDelete: .cascade)
            table.column("createdAt", .datetime).notNull()
            table.primaryKey(["meetingId", "artifactId"])
        }
    }
}
