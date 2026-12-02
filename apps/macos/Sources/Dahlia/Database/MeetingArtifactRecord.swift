import Foundation
import GRDB

/// A meeting's link to an artifact in the same Workspace. Deleting either side removes only the link.
struct MeetingArtifactRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "meeting_artifacts"

    var meetingId: UUID
    var artifactId: UUID
    var createdAt: Date

    static func createTable(in db: Database) throws {
        try db.create(table: databaseTableName) { table in
            table.column("meetingId", .blob).notNull().references("meetings", column: "id", onDelete: .cascade)
            table.column("artifactId", .blob).notNull().indexed().references("artifacts", column: "id", onDelete: .cascade)
            table.column("createdAt", .datetime).notNull()
            table.primaryKey(["meetingId", "artifactId"])
        }
    }
}
