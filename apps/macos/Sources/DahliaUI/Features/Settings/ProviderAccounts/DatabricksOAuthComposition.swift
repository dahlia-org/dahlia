import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts
import Foundation

package extension DatabricksOAuthStorage {
    /// Connections live in the app database's `provider_accounts` table, which the app sets once it opens; credentials stay
    /// in the Keychain under the profile.
    static func local(
        profile: DahliaRuntimeProfile = DahliaApplicationSupport.profile(),
        preferences: PreferencesAccess = PreferencesAccess(),
        didSaveConnections: @escaping @Sendable ([DatabricksConnection]) -> Void = { _ in },
        database: @escaping @Sendable () -> (any WriteDatabase)? = { nil }
    ) -> Self {
        let prefix = "databricksOAuth.\(profile.rawValue)"
        return Self(
            loadConnections: {
                guard let dbQueue = database() else { return [] }
                return try ProviderAccountRegistry(database: dbQueue).accounts(kind: ProviderAccountRecord.databricksKind)
                    .map(DatabricksConnection.init)
            },
            saveConnections: { connections in
                guard let dbQueue = database() else { throw OAuthError.credentialStorageFailed }
                try ProviderAccountRegistry(database: dbQueue).replaceDatabricksConnections(
                    connections.map { ProviderAccountRecord($0, createdAt: .now) }
                )
                didSaveConnections(connections)
            },
            renameConnection: { id, name in
                guard let dbQueue = database() else { throw OAuthError.credentialStorageFailed }
                try ProviderAccountRegistry(database: dbQueue).rename(id: id, name: name)
            },
            loadCredential: { id in
                guard let value = KeychainService.load(key: prefix + "." + id.uuidString) else { return nil }
                return try JSONDecoder().decode(DatabricksOAuthCredential.self, from: Data(value.utf8))
            },
            saveCredential: { id, credential in
                let data = try JSONEncoder().encode(credential)
                try KeychainService.save(key: prefix + "." + id.uuidString, value: String(decoding: data, as: UTF8.self))
            },
            deleteCredential: { id in
                try KeychainService.deleteOrThrow(key: prefix + "." + id.uuidString)
            },
            removeProviderRegistrations: { connection in
                guard let url = URL(string: connection.host) else { throw AIConfigurationError.invalidDatabricksWorkspaceURL }
                try AgentMCPSettings.removeProviderAccount(
                    AgentMCPProvider.id(for: url), agentURL: PiAgentDirectoryLocator().piDirectoryURL, defaults: preferences
                )
            }
        )
    }
}

package extension DatabricksOAuthStorage {
    /// Releases up to 0.29 kept one connection in app defaults. It is not carried over (the user signs in again), so its
    /// keys and Keychain credential are removed once.
    static func removeLegacyConnections(
        profile: DahliaRuntimeProfile = DahliaApplicationSupport.profile(),
        defaults: PreferencesAccess,
        deleteCredential: (String) -> Void = { try? KeychainService.deleteOrThrow(key: $0) }
    ) {
        let prefix = "databricksOAuth.\(profile.rawValue)"
        var legacy: [DatabricksConnection] = []
        if let data = defaults.optionalValue(for: PreferenceKey<Data>(prefix + ".connection")),
           let connection = try? JSONDecoder().decode(DatabricksConnection.self, from: data) {
            legacy.append(connection)
        }
        if let data = defaults.optionalValue(for: PreferenceKey<Data>(prefix + ".connections")),
           let connections = try? JSONDecoder().decode([DatabricksConnection].self, from: data) {
            legacy += connections
        }
        for connection in legacy {
            deleteCredential(prefix + "." + connection.id.uuidString)
        }
        defaults.remove(for: PreferenceKey<Any>(prefix + ".connection"))
        defaults.remove(for: PreferenceKey<Any>(prefix + ".connections"))
    }
}

package extension DatabricksConnection {
    init(_ record: ProviderAccountRecord) {
        self.init(id: record.id, host: record.origin, email: record.email, workspaceID: record.workspaceID, name: record.name)
    }
}

package extension ProviderAccountRecord {
    init(_ connection: DatabricksConnection, createdAt: Date) {
        self.init(
            id: connection.id,
            origin: connection.host,
            clientID: DatabricksOAuthService.clientID,
            createdAt: createdAt,
            kind: Self.databricksKind,
            email: connection.email,
            workspaceID: connection.workspaceID
        )
    }
}
