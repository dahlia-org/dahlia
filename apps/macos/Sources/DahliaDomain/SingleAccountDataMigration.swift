import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct SingleAccountDataMigration: Sendable {
    private let database: any DatabaseWriter
    private static let accountKey = AppAccount.key
    package init(database: any DatabaseWriter) { self.database = database }

    package func sourceConnectionID() throws -> UUID? {
        let row = try database.read { db in
            try Row.fetchOne(db, sql: """
            SELECT accountConnectionId, databricksConnectionId FROM workspaces ORDER BY lastOpenedAt DESC, id LIMIT 1
            """)
        }
        return (row?["accountConnectionId"] as UUID?) == nil ? row?["databricksConnectionId"] : nil
    }

    package func moveRows(source: UUID?) throws {
        try database.write { db in
            if let source { try moveRows(from: source, in: db) }
            try db.execute(sql: "UPDATE workspaces SET databricksConnectionId = NULL WHERE databricksConnectionId IS NOT NULL")
        }
    }

    package func providerOrigin(source: UUID?) throws -> String? {
        try database.read { db in
            try (source.flatMap { try ProviderAccountRecord.fetchOne(db, key: $0) }
                ?? ProviderAccountRecord.databricksWorkspaces.order(Column("createdAt"), Column("id")).fetchOne(db))?.origin
        }
    }

    package func renameModelReferences(from legacy: String, to host: String) throws {
        try database.write { db in
            for (table, column) in try Self.modelColumns(in: db) {
                let name = column.quotedDatabaseIdentifier
                // A model reference is the whole value, or a JSON string within the generation settings.
                try db.execute(
                    sql: """
                    UPDATE \(table.quotedDatabaseIdentifier) SET \(name) = CASE
                        WHEN \(name) LIKE ? THEN ? || substr(\(name), ?)
                        ELSE REPLACE(\(name), ?, ?) END
                    WHERE \(name) LIKE ? OR \(name) LIKE ?
                    """,
                    arguments: [
                        legacy + "/%", host, legacy.count + 1,
                        "\"\(legacy)/", "\"\(host)/",
                        legacy + "/%", "%\"\(legacy)/%",
                    ]
                )
            }
        }
    }

    private static func modelColumns(in db: Database) throws -> [(String, String)] {
        try Row.fetchAll(db, sql: """
        SELECT m.name AS tableName, p.name AS columnName FROM sqlite_master m JOIN pragma_table_info(m.name) p
        WHERE m.type = 'table' AND p.name IN ('model', 'chatModelID', 'generationSettings')
        """).map { ($0["tableName"], $0["columnName"]) }
    }

    private func moveRows(from source: UUID, in db: Database) throws {
        let tables = try String.fetchAll(db, sql: """
        SELECT m.name FROM sqlite_master m JOIN pragma_table_info(m.name) p
        WHERE m.type = 'table' AND p.name = 'accountID'
        """)
        for table in tables {
            try db.execute(
                sql: "UPDATE OR REPLACE \(table.quotedDatabaseIdentifier) SET accountID = ? WHERE accountID = ?",
                arguments: [Self.accountKey, source.uuidString.lowercased()]
            )
        }
    }
}
