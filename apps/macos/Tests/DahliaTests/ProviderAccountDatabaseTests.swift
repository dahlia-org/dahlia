import DahliaProviderAccounts
import Foundation
@testable import Dahlia
@testable import DahliaAI
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    struct ProviderAccountDatabaseTests {
        @Test
        func providerSnapshotsAndRevocationBelongToOneGraph() {
            let connection = DatabricksConnection(id: .v7(), host: "https://first.example.com")
            let first = ProviderAccountDirectory()
            let second = ProviderAccountDirectory()
            first.setDatabricksConnections([connection])
            let account = ProviderAccount.databricks(connectionID: connection.id)
            #expect(first.accounts == [account])
            #expect(second.accounts.isEmpty)
            #expect(first.account(piProviderID: "first.example.com") == account)
            #expect(second.account(piProviderID: "first.example.com") == nil)

            let context = PiRuntimeContextStore()
            context.apply(providers: [account], directory: first)
            second.setDatabricksConnections([connection])
            first.setDatabricksConnections([])
            #expect(context.configuration.providers["first.example.com"] == account)
            #expect(!first.accounts.contains(account))
            #expect(second.accounts.contains(account))
            #expect(ProviderAccountDirectory().accounts.isEmpty)
        }

        @Test
        func providerStorageBelongsToItsPreparedGraph() throws {
            let firstDB = try AppDatabaseManager(path: ":memory:")
            let secondDB = try AppDatabaseManager(path: ":memory:")
            let first = ProviderAccountDatabase()
            let second = ProviderAccountDatabase()
            let firstStorage = DatabricksOAuthStorage.local(database: first.current)
            let secondStorage = DatabricksOAuthStorage.local(database: second.current)
            let connection = DatabricksConnection(id: .v7(), host: "https://first.example.com")
            #expect(throws: ProviderStorageError.self) { try first.repository() }
            #expect(throws: OAuthError.self) { try firstStorage.saveConnections([connection]) }

            first.configure(AppDataStore(writer: firstDB.dbQueue))
            second.configure(AppDataStore(writer: secondDB.dbQueue))
            try firstStorage.saveConnections([connection])
            #expect(try firstStorage.loadConnections() == [connection])
            #expect(try secondStorage.loadConnections().isEmpty)
            #expect(try DatabricksOAuthStorage.local().loadConnections().isEmpty)

            let google = GoogleProviderAccount(
                id: .v7(), account: GoogleCalendarAccount(id: "first", displayName: "first@example.com", email: "first@example.com")
            )
            let firstGoogle = GoogleProviderAccountStorage.local(database: first.current)
            let secondGoogle = GoogleProviderAccountStorage.local(database: second.current)
            try firstGoogle.save(google)
            #expect(try firstGoogle.load() == [google])
            #expect(try secondGoogle.load().isEmpty)
            #expect(try GoogleProviderAccountStorage.local().load().isEmpty)
            try secondStorage.saveConnections([])
            #expect(try firstStorage.loadConnections() == [connection])
        }
    }
#endif
