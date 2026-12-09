import Foundation
import Synchronization

/// A service offered by a provider account. Storage holds backups (Google Drive, a Databricks volume); tracing receives
/// the OTel collector's traces, metrics and logs; database is reserved.
package enum ProviderCapability: String, CaseIterable, Sendable {
    case model
    case mcp
    case calendar
    case storage
    case tracing
    case database
}

/// An external connection whose credential the app holds in the Keychain. Pi holds the ChatGPT and Anthropic sign-ins
/// itself, so they are not provider accounts here.
package enum ProviderAccount: Hashable, Sendable {
    package static let legacyDatabricksProviderID = "databricks"

    package static func providerID(for url: URL) -> String {
        (url.host() ?? url.absoluteString) + (url.port.map { ":\($0)" } ?? "")
    }

    case databricks(connectionID: UUID)
    case google(connectionID: UUID)

    package var connectionID: UUID {
        switch self {
        case let .databricks(connectionID), let .google(connectionID): connectionID
        }
    }

    package var databricksConnectionID: UUID? {
        guard case let .databricks(connectionID) = self else { return nil }
        return connectionID
    }

    package var capabilities: Set<ProviderCapability> {
        switch self {
        case .databricks: [.model, .mcp, .calendar, .storage, .tracing]
        case .google: [.calendar, .storage]
        }
    }

}

/// The provider accounts on this Mac. The app's one account uses all of them at once.
package final class ProviderAccountDirectory: Sendable {
    package let databricksChanges = MainActorEventSource<Void>()
    package let googleAccountsChanges = MainActorEventSource<Void>()
    package let googleRouteChanges = MainActorEventSource<Void>()
    package let googleSessionChanges = MainActorEventSource<GoogleProviderAccountSessionChange>()
    package let storageAuthorizationChanges = MainActorEventSource<UUID>()
    private let googleCredentials = Mutex<[UUID?: MainActorEventSource<Bool>]>([:])

    package func googleCredentialChanges(accountID: UUID?) -> MainActorEventSource<Bool> {
        googleCredentials.withLock {
            if let source = $0[accountID] { return source }
            let source = MainActorEventSource<Bool>()
            $0[accountID] = source
            return source
        }
    }

    package let settingsChanges = MainActorEventSource<ProviderAccountSettingsChanged>()
    private let registeredGoogleAccounts: Mutex<[GoogleProviderAccount]>
    private let registeredDatabricksConnections: Mutex<[Connection]>

    package init(connections: [Connection] = [], googleAccounts: [GoogleProviderAccount] = []) {
        registeredDatabricksConnections = Mutex(connections)
        registeredGoogleAccounts = Mutex(googleAccounts)
    }

    package func googleConnections() -> [GoogleProviderAccount] {
        registeredGoogleAccounts.withLock { $0 }
    }

    @discardableResult
    package func setGoogleAccounts(_ accounts: [GoogleProviderAccount]) -> Bool {
        registeredGoogleAccounts.withLock {
            guard $0 != accounts else { return false }
            $0 = accounts
            return true
        }
    }

    package struct Connection: Equatable, Sendable {
        package let id: UUID
        package let workspaceURL: URL

        package init(id: UUID, workspaceURL: URL) {
            self.id = id
            self.workspaceURL = workspaceURL
        }

        /// The workspace host, as Pi names the connection's provider.
        package var piProviderID: String { ProviderAccount.providerID(for: workspaceURL) }
    }

    package func databricksConnections() -> [Connection] {
        registeredDatabricksConnections.withLock { $0 }
    }

    /// Startup and the OAuth storage owner publish only after the provider rows are durable.
    package func setDatabricksConnections(_ connections: [DatabricksConnection]) {
        let snapshot = connections.compactMap { connection in
            URL(string: connection.host).map { Connection(id: connection.id, workspaceURL: $0) }
        }
        registeredDatabricksConnections.withLock { $0 = snapshot }
    }
}

package extension ProviderAccountDirectory {
    /// The provider accounts the app's account uses: every Databricks connection, then every Google account. Features
    /// ask for a capability instead of naming a connection.
    var accounts: [ProviderAccount] {
        databricksConnections().map { .databricks(connectionID: $0.id) }
            + googleConnections().map { .google(connectionID: $0.id) }
    }

    var modelAccounts: [ProviderAccount] { accounts.filter { $0.capabilities.contains(.model) } }

    func account(offering capability: ProviderCapability) -> ProviderAccount? {
        accounts.first { $0.capabilities.contains(capability) }
    }

    func piProviderID(for account: ProviderAccount) -> String {
        switch account {
        case let .databricks(connectionID):
            databricksConnections().first { $0.id == connectionID }?.piProviderID
                ?? ProviderAccount.legacyDatabricksProviderID
        case let .google(connectionID): "google-\(connectionID.uuidString)"
        }
    }

    /// The provider account behind a Pi provider ID that asks Dahlia for a token, if the app bridges it.
    func account(piProviderID: String) -> ProviderAccount? {
        modelAccounts.first { self.piProviderID(for: $0) == piProviderID }
    }
}
