import CryptoKit
import DahliaDomain
import DahliaFoundation
import Foundation
import Network

extension GoogleSignInAdapter {
    func storedSessionLookup() async -> StoredGoogleSessionLookup? {
        guard !isDisconnectPending else { return nil }
        let sessionKind = sessionKind
        let snapshot = await Self.loadStoredSessionSnapshot(sessionKind: sessionKind)
        return isDisconnectPending ? nil : snapshot.lookup
    }

    nonisolated static func loadStoredSessionSnapshot(
        sessionKind: GoogleAuthSessionKind
    ) async -> StoredGoogleSessionSnapshot {
        let (lookup, generation) = await keychainWorker.snapshot(for: sessionKind) { () -> StoredGoogleSessionLookup? in
            loadStoredSession(key: sessionKind.keychainKey).map {
                StoredGoogleSessionLookup(session: $0, keychainKey: sessionKind.keychainKey)
            }
        }
        let currentLookup = lookup.map {
            StoredGoogleSessionLookup(session: $0.session, keychainKey: $0.keychainKey, generation: generation)
        }
        return StoredGoogleSessionSnapshot(lookup: currentLookup, generation: generation)
    }

    func save(
        _ session: StoredGoogleSession,
        migrating lookup: StoredGoogleSessionLookup?,
        generation: UInt64,
        replacingSession: Bool = false
    ) async -> Bool {
        let key = sessionKind.keychainKey
        let sessionKind = sessionKind
        return await Self.save(
            session,
            key: key,
            migrating: lookup,
            sessionKind: sessionKind,
            generation: generation,
            replacingSession: replacingSession
        )
    }

    nonisolated static func save(
        _ session: StoredGoogleSession,
        key: String,
        migrating _: StoredGoogleSessionLookup?,
        sessionKind: GoogleAuthSessionKind,
        generation: UInt64,
        replacingSession: Bool = false
    ) async -> Bool {
        let operation: @Sendable () throws -> Void = {
            try saveStoredSession(session, key: key)
        }
        return await (
            try? keychainWorker.performIfCurrent(for: sessionKind, generation: generation, replacingSession: replacingSession, operation)
        ) ??
            false
    }

    private nonisolated static func saveStoredSession(_ session: StoredGoogleSession, key: String) throws {
        let data = try JSONEncoder().encode(session)
        try KeychainService.save(key: key, value: String(decoding: data, as: UTF8.self))
    }

    private nonisolated static func loadStoredSession(key: String) -> StoredGoogleSession? {
        guard let json = KeychainService.load(key: key),
              let data = json.data(using: .utf8)
        else {
            return nil
        }
        return try? JSONDecoder().decode(StoredGoogleSession.self, from: data)
    }

    func postSessionChange(disconnected: Bool) {
        NotificationCenter.default.post(
            name: sessionDidChangeNotification,
            object: disconnected ? GoogleAuthSessionChangeReason.disconnected : nil
        )
        if let accountID = sessionKind.accountID {
            NotificationCenter.default.post(GoogleProviderAccountSessionChange(accountID: accountID, disconnected: disconnected))
        }
    }

    package var isDisconnectPending: Bool {
        Self.disconnectPendingUserDefaultsKeys(for: sessionKind).contains {
            preferences.value(for: $0, default: false)
        }
    }

    func markDisconnectPending(for kind: GoogleAuthSessionKind) {
        preferences.set(true, for: Self.disconnectPendingUserDefaultsKey(for: kind))
    }

    func clearDisconnectPending() {
        // Successful deletion or explicit sign-in completes the pending removal.
        for key in Self.disconnectPendingUserDefaultsKeys(for: sessionKind) {
            preferences.remove(for: key)
        }
    }

    package static func disconnectPendingUserDefaultsKey(for kind: GoogleAuthSessionKind) -> String {
        "\(disconnectPendingUserDefaultsKeyPrefix).\(kind.keychainKey)"
    }

    package static func disconnectPendingUserDefaultsKeys(for kind: GoogleAuthSessionKind) -> [String] {
        [disconnectPendingUserDefaultsKey(for: kind)]
    }

    /// Failed first registrations have no SQLite row, so recover their cleanup identity from the durable marker.
    package nonisolated static func pendingDisconnectAccountIDs(defaults: UserDefaults) -> [UUID] {
        let prefix = "\(disconnectPendingUserDefaultsKeyPrefix).\(GoogleAuthSessionKind.keychainKey)."
        return defaults.dictionaryRepresentation().compactMap { key, value in
            guard key.hasPrefix(prefix), value as? Bool == true else { return nil }
            return UUID(uuidString: String(key.dropFirst(prefix.count)))
        }.sorted { $0.uuidString < $1.uuidString }
    }

    package static func shouldRestoreStoredSession(disconnectPending: Bool, hasStoredSession: Bool) -> Bool {
        !disconnectPending && hasStoredSession
    }

    /// Removes the Drive tokens the retired Google Drive export stored, and the retired OAuth client secret override.
    @concurrent
    package static func deleteRetiredCredentials() async {
        KeychainService.delete(key: "googleOAuthClientSecretOverride")
        for key in GoogleAuthSessionKind.retiredKeychainKeys {
            KeychainService.delete(key: key)
        }
        KeychainService.delete(key: retiredDriveKeychainKey)
        KeychainService.delete(key: GoogleAuthSessionKind.keychainKey)
        KeychainService.delete(key: "\(retiredDriveKeychainKey).\(AppAccount.key)")
    }

    func clearStoredSession() async throws {
        try await Self.keychainWorker.perform {
            try KeychainService.deleteOrThrow(key: sessionKind.keychainKey)
        }
    }

    // A sign-in keeps the scopes the provider account already holds, so asking for Drive never drops Calendar. The
    // retired Drive scope is not carried over; without `include_granted_scopes` the new token lacks it.
}
