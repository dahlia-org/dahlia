import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct ProviderAccountRegistry: Sendable {
    private let database: any WriteDatabase
    package init(database: any WriteDatabase) { self.database = database }

    package func accounts(kind: String? = nil) throws -> [ProviderAccountRecord] {
        try database.read { db in
            let request = kind.map { ProviderAccountRecord.filter(Column("kind") == $0) } ?? ProviderAccountRecord.all()
            return try request.order(Column("createdAt"), Column("id")).fetchAll(db)
        }
    }

    package func settingsSummary() async throws -> JSONValue {
        try await database.read { db in
            try .array(ProviderAccountRecord.fetchAll(db).map { record in
                let settings = try JSONDecoder().decode(ProviderAccountSettings.self, from: Data(record.settingsJSON.utf8))
                return .object([
                    "id": .string(record.id.uuidString), "kind": .string(record.kind), "origin": .string(record.origin),
                    "catalog": settings.databricks?.catalog.map(JSONValue.string) ?? .null,
                    "schema": settings.databricks?.schema.map(JSONValue.string) ?? .null,
                    "googleDriveFolder": settings.cloudStorage?.googleDriveFolderName.map(JSONValue.string) ?? .null,
                ])
            })
        }
    }

    package func replaceDatabricksConnections(_ records: [ProviderAccountRecord]) throws {
        try database.write { db in
            let kept = records.map(\.id)
            try ProviderAccountRecord.databricksWorkspaces.filter(!kept.contains(Column("id"))).deleteAll(db)
            for var record in records {
                let stored = try ProviderAccountRecord.fetchOne(db, key: record.id)
                record.createdAt = stored?.createdAt ?? record.createdAt
                record.name = stored?.name
                record.settingsJSON = stored?.settingsJSON ?? "{}"
                try record.save(db)
            }
        }
    }

    package func saveGoogleAccount(_ record: ProviderAccountRecord) throws {
        try database.write { db in
            let previous = try ProviderAccountRecord.fetchOne(db, key: record.id)
            var record = record
            record.createdAt = previous?.createdAt ?? record.createdAt
            record.settingsJSON = previous?.settingsJSON ?? "{}"
            try record.save(db)
        }
    }

    package func rename(id: UUID, name: String?) throws {
        try database.write { db in
            try db.execute(sql: "UPDATE provider_accounts SET name = ? WHERE id = ?", arguments: [name, id])
        }
    }

    package func removeGoogleAccount(id: UUID) throws {
        _ = try database.write { db in
            try ProviderAccountRecord.filter(Column("kind") == "google").filter(Column("id") == id).deleteAll(db)
        }
    }
}
