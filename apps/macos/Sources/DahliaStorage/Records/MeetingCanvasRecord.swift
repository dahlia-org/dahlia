import DahliaFoundation
import Foundation
import GRDB

/// The Canvas an agent drew for one meeting (`canvas/v1` JSON). `dahlia-mcp` writes it; the app renders and deletes it.
package struct MeetingCanvasRecord: Codable, Sendable {
    package var meetingId: UUID
    package var body: String
    package var revision: Int
    package var createdAt: Date
    package var updatedAt: Date

    package init(
        meetingId: UUID,
        body: String,
        revision: Int,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.meetingId = meetingId
        self.body = body
        self.revision = revision
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

extension MeetingCanvasRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "meeting_canvases"

    package static func createTable(in db: Database) throws {
        try db.create(table: databaseTableName) { table in
            table.primaryKey("meetingId", .blob).references("meetings", column: "id", onDelete: .cascade)
            table.column("body", .text).notNull()
            table.column("revision", .integer).notNull()
            table.column("createdAt", .datetime).notNull()
            table.column("updatedAt", .datetime).notNull()
        }
    }
}
