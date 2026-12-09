import DahliaFoundation
import DahliaProviderAccounts
import Foundation
import Synchronization

final class DatabricksTestStorage: Sendable {
    struct State {
        var connections: [DatabricksConnection] = []
        /// The oldest connection, for tests of a single workspace.
        var connection: DatabricksConnection? {
            get { connections.first }
            set { connections = newValue.map { [$0] } ?? [] }
        }

        var credentials: [UUID: DatabricksOAuthCredential] = [:]
        var failSave = false
    }

    let state: Mutex<State>
    init(connection: DatabricksConnection? = nil) { state = Mutex(State(connections: connection.map { [$0] } ?? [])) }
    var storage: DatabricksOAuthStorage {
        DatabricksOAuthStorage(
            loadConnections: { self.state.withLock { $0.connections } },
            saveConnections: { connections in self.state.withLock { $0.connections = connections } },
            loadCredential: { id in self.state.withLock { $0.credentials[id] } },
            saveCredential: { id, token in
                try self.state.withLock {
                    if $0.failSave { throw OAuthError.credentialStorageFailed }
                    $0.credentials[id] = token
                }
            },
            deleteCredential: { id in _ = self.state.withLock { $0.credentials.removeValue(forKey: id) } }
        )
    }
}
