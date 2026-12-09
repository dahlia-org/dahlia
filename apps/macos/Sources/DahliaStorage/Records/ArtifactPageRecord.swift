import DahliaFoundation
import Foundation
import GRDB

extension ArtifactPageRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "artifact_pages"

    package static func createTable(in db: Database) throws {
        try db.create(table: databaseTableName) { table in
            table.primaryKey("id", .blob)
            table.column("artifactId", .blob).notNull().references("artifacts", column: "id", onDelete: .cascade)
            table.column("position", .integer).notNull()
            table.column("body", .text).notNull()
            table.column("revision", .integer).notNull()
            table.column("updatedAt", .datetime).notNull()
        }
        try db.create(index: "artifact_pages_on_artifactId_position", on: databaseTableName, columns: ["artifactId", "position"])
    }
}
