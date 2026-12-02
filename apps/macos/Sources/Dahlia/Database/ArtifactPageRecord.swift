import Foundation
import GRDB

/// One page of an artifact. `revision` changes only with the body; `position` is display order.
struct ArtifactPageRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "artifact_pages"

    var id: UUID
    var artifactId: UUID
    var position: Int
    /// The page as JSON in its kind's notation; references inside it are public TypeIDs.
    var body: String
    var revision: Int
    var updatedAt: Date

    static func createTable(in db: Database) throws {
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
