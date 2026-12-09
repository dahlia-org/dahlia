import DahliaFoundation
import Foundation
import GRDB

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
