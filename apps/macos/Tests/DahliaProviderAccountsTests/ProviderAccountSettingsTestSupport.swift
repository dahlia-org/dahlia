import DahliaFoundation
import DahliaProviderAccounts
import DahliaStorage
@testable import DahliaDomain
#if canImport(Testing)
    import Foundation
    import GRDB
    @testable import Dahlia
    @testable import DahliaUI

    struct ProviderSettingsFixture: Sendable {
        let dbQueue: any WriteDatabase
        let repository: ProviderAccountSettingsStore
    }

    func providerSettingsRepository(accounts: [ProviderAccount]) async throws -> ProviderSettingsFixture {
        let database = try await Task.detached { try AppDatabaseManager(path: ":memory:") }.value
        let repository = ProviderAccountSettingsStore(dbQueue: database.dbQueue)
        try await database.dbQueue.write { db in
            for account in accounts {
                let kind = switch account {
                case .google: "google"
                case .databricks: "databricks"
                }
                try ProviderAccountRecord(
                    id: account.connectionID, origin: "https://workspace.example/\(account.connectionID)",
                    clientID: "test", createdAt: .now, kind: kind
                ).insert(db)
            }
        }
        return ProviderSettingsFixture(dbQueue: database.dbQueue, repository: repository)
    }

    /// Exercise validation before the model's notification observer can invalidate the transfer.
    func setDatabricksLocationWithoutNotification(_ value: String, id: UUID, repository: ProviderSettingsFixture) async throws {
        let settings = ProviderAccountSettings(databricks: DatabricksCatalogSchema(value).map { .init(catalog: $0.catalog, schema: $0.schema) })
        let json = try String(decoding: JSONEncoder().encode(settings), as: UTF8.self)
        try await repository.dbQueue.write { db in
            try db.execute(sql: "UPDATE provider_accounts SET settingsJSON = ? WHERE id = ?", arguments: [json, id])
        }
    }

    func setGoogleDriveFolderWithoutNotification(_ value: String, id: UUID, repository: ProviderSettingsFixture) async throws {
        let settings = ProviderAccountSettings(cloudStorage: .init(googleDriveFolderName: value.nilIfBlank))
        let json = try String(decoding: JSONEncoder().encode(settings), as: UTF8.self)
        try await repository.dbQueue.write { db in
            try db.execute(sql: "UPDATE provider_accounts SET settingsJSON = ? WHERE id = ?", arguments: [json, id])
        }
    }
#endif
