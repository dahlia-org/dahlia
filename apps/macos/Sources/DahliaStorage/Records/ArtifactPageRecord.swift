import DahliaFoundation
import Foundation
import GRDB

/// One page of an artifact. `revision` changes only with the body; `position` is display order.
package struct ArtifactPageRecord: Codable, Sendable {
    package var id: UUID
    package var artifactId: UUID
    package var position: Int
    /// The page as JSON in its kind's notation; references inside it are public TypeIDs.
    package var body: String
    package var revision: Int
    package var updatedAt: Date

    package init(
        id: UUID,
        artifactId: UUID,
        position: Int,
        body: String,
        revision: Int,
        updatedAt: Date
    ) {
        self.id = id
        self.artifactId = artifactId
        self.position = position
        self.body = body
        self.revision = revision
        self.updatedAt = updatedAt
    }
}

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
