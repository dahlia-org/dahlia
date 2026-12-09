import DahliaDomain
import DahliaFoundation
import Foundation

package struct DatabricksOAuthCredential: Codable, Sendable {
    package init(accessToken: String, refreshToken: String, expirationDate: Date, tokenEndpoint: URL) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expirationDate = expirationDate
        self.tokenEndpoint = tokenEndpoint
    }

    package let accessToken: String
    package let refreshToken: String
    package let expirationDate: Date
    package let tokenEndpoint: URL
}

package struct DatabricksOAuthStorage: Sendable {
    package init(
        loadConnections: @escaping @Sendable () throws -> [DatabricksConnection],
        saveConnections: @escaping @Sendable ([DatabricksConnection]) throws -> Void,
        renameConnection: @escaping @Sendable (UUID, String?) throws -> Void = { _, _ in },
        loadCredential: @escaping @Sendable (UUID) throws -> DatabricksOAuthCredential?,
        saveCredential: @escaping @Sendable (UUID, DatabricksOAuthCredential) throws -> Void,
        deleteCredential: @escaping @Sendable (UUID) throws -> Void,
        removeProviderRegistrations: @escaping @Sendable (DatabricksConnection) throws -> Void = { _ in }
    ) {
        self.loadConnections = loadConnections
        self.saveConnections = saveConnections
        self.renameConnection = renameConnection
        self.loadCredential = loadCredential
        self.saveCredential = saveCredential
        self.deleteCredential = deleteCredential
        self.removeProviderRegistrations = removeProviderRegistrations
    }

    /// Connected workspaces, oldest first.
    package var loadConnections: @Sendable () throws -> [DatabricksConnection]
    package var saveConnections: @Sendable ([DatabricksConnection]) throws -> Void
    /// Names a connection, or clears its name with nil. Saving connections keeps the name.
    package var renameConnection: @Sendable (UUID, String?) throws -> Void = { _, _ in }
    package var loadCredential: @Sendable (UUID) throws -> DatabricksOAuthCredential?
    package var saveCredential: @Sendable (UUID, DatabricksOAuthCredential) throws -> Void
    package var deleteCredential: @Sendable (UUID) throws -> Void
    package var removeProviderRegistrations: @Sendable (DatabricksConnection) throws -> Void = { _ in }

}
