import DahliaFoundation
import Foundation
import GRDB

extension ArtifactRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "artifacts"

    package static func createTable(in db: Database) throws {
        try db.create(table: databaseTableName) { table in
            table.primaryKey("id", .blob)
            table.column("workspace_id", .blob).notNull().indexed().references("workspaces", column: "id", onDelete: .cascade)
            table.column("kind", .text).notNull()
            table.column("apiVersion", .text).notNull()
            table.column("title", .text).notNull()
            table.column("header", .text).notNull()
            table.column("revision", .integer).notNull()
            table.column("createdAt", .datetime).notNull()
            table.column("updatedAt", .datetime).notNull()
        }
    }
}
