import DahliaFoundation
import Foundation
import GRDB

/// A meeting's link to an artifact in the same Workspace. Deleting either side removes only the link.
package struct MeetingArtifactRecord: Codable, Sendable {
    package var meetingId: UUID
    package var artifactId: UUID
    package var createdAt: Date

    package init(
        meetingId: UUID,
        artifactId: UUID,
        createdAt: Date
    ) {
        self.meetingId = meetingId
        self.artifactId = artifactId
        self.createdAt = createdAt
    }
}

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
