import DahliaDomain
import DahliaFoundation
import Foundation

package struct GoogleProviderAccountStorage: Sendable {
    package var load: @Sendable () throws -> [GoogleProviderAccount]
    package var save: @Sendable (GoogleProviderAccount) throws -> Void
    package var remove: @Sendable (UUID) throws -> Void

    package static func local(database: @escaping @Sendable () -> (any WriteDatabase)? = { nil }) -> Self {
        Self(
            load: {
                guard let queue = database() else { return [] }
                return try ProviderAccountRegistry(database: queue).accounts(kind: "google").map { record in
                    GoogleProviderAccount(id: record.id, account: GoogleCalendarAccount(
                        id: record.workspaceID ?? "", displayName: record.email ?? L10n.google, email: record.email ?? ""
                    ), name: record.name)
                }
            },
            save: { account in
                guard let queue = database() else { throw OAuthError.credentialStorageFailed }
                try ProviderAccountRegistry(database: queue).saveGoogleAccount(ProviderAccountRecord(
                    id: account.id, origin: "https://accounts.google.com/#\(account.id.uuidString)",
                    clientID: GoogleCalendarConfiguration.clientID ?? "", createdAt: .now,
                    kind: "google", email: account.account.email, workspaceID: account.account.id, name: account.name
                ))
            },
            remove: { id in
                guard let queue = database() else { throw OAuthError.credentialStorageFailed }
                try ProviderAccountRegistry(database: queue).removeGoogleAccount(id: id)
            }
        )
    }

    package init(
        load: @escaping @Sendable () throws -> [GoogleProviderAccount],
        save: @escaping @Sendable (GoogleProviderAccount) throws -> Void,
        remove: @escaping @Sendable (UUID) throws -> Void
    ) {
        self.load = load
        self.save = save
        self.remove = remove
    }
}

/// Keeps provider metadata IO off MainActor and orders registration, rename and removal.
package actor GoogleProviderAccountWorker {
    private let storage: GoogleProviderAccountStorage
    private let pendingDisconnects: @Sendable () async -> [UUID]
    package init(
        storage: GoogleProviderAccountStorage = .local(),
        preferences: PreferencesAccess = PreferencesAccess(),
        pendingDisconnects: (@Sendable () async -> [UUID])? = nil
    ) {
        self.storage = storage
        self.pendingDisconnects = pendingDisconnects ?? { preferences.withDefaults { GoogleSignInAdapter.pendingDisconnectAccountIDs(defaults: $0) } }
    }

    package func pendingDisconnectIDs() async -> [UUID] { await pendingDisconnects() }
    package func load() throws -> [GoogleProviderAccount] { try storage.load() }
    package func save(_ account: GoogleProviderAccount) throws { try storage.save(account) }
    package func remove(_ id: UUID) throws { try storage.remove(id) }
}
