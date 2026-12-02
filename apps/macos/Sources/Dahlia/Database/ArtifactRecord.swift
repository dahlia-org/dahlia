import Foundation
import GRDB

/// A Workspace-owned artifact (now `slides`) that agents write through `dahlia-mcp`; its pages are `artifact_pages` rows.
struct ArtifactRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "artifacts"

    var id: UUID
    var workspaceId: UUID
    var kind: String
    var apiVersion: String
    var title: String
    /// Kind-specific attributes as JSON; slides keep `theme` and `authorNotes`.
    var header: String
    var revision: Int
    var createdAt: Date
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case workspaceId = "workspace_id"
        case id, kind, apiVersion, title, header, revision, createdAt, updatedAt
    }

    static func createTable(in db: Database) throws {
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
