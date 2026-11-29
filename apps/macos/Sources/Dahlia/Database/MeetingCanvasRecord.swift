import Foundation
import GRDB

/// The Canvas an agent drew for one meeting (`canvas/v1` JSON). `dahlia-mcp` writes it; the app renders and deletes it.
struct MeetingCanvasRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "meeting_canvases"

    var meetingId: UUID
    var body: String
    var revision: Int
    var createdAt: Date
    var updatedAt: Date

    static func createTable(in db: Database) throws {
        try db.create(table: databaseTableName) { table in
            table.primaryKey("meetingId", .blob).references("meetings", column: "id", onDelete: .cascade)
            table.column("body", .text).notNull()
            table.column("revision", .integer).notNull()
            table.column("createdAt", .datetime).notNull()
            table.column("updatedAt", .datetime).notNull()
        }
    }
}
