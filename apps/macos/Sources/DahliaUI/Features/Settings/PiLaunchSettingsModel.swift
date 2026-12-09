import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

/// Edits the environment variables the account's Pi processes get. Every change is saved at once and applies to Pi
/// processes started afterward. A secret's value goes to the Keychain, off MainActor, and is never read back.
@MainActor
@Observable
package final class PiLaunchSettingsModel {
    package private(set) var settings: PiLaunchSettings {
        didSet {
            if oldValue.commandDiscovery != settings.commandDiscovery { commandDiscoveryRevision += 1 }
        }
    }

    package private(set) var commandDiscoveryRevision = 0
    /// Secrets with a stored value, so the field can show that one is saved without reading it.
    package private(set) var storedSecretIDs: Set<UUID> = []

    package let preferences: PreferencesAccess
    private let credentials: CredentialStore

    /// The Keychain by default; tests use memory.
    package typealias Secrets = CredentialStore.Storage

    package init(preferences: PreferencesAccess, secrets: Secrets = .keychain) {
        self.preferences = preferences
        credentials = CredentialStore(storage: secrets)
        settings = preferences.piLaunchSettings
    }

    /// Checks which secrets have a stored value, without returning the values.
    package func refreshStoredSecrets() async throws {
        let keys = settings.variables.filter(\.isSecret).map { ($0.id, secretKey($0.id)) }
        let stored = try await credentials.storedKeys(keys.map(\.1))
        let currentIDs = Set(settings.variables.filter(\.isSecret).map(\.id))
        storedSecretIDs = Set(keys.filter { stored.contains($0.1) && currentIDs.contains($0.0) }.map(\.0))
    }

    package func addVariable() {
        settings.variables.append(.init(id: .v7(), name: "", value: ""))
        save()
    }

    package func setName(_ name: String, of id: UUID) {
        update(id) { $0.name = name }
    }

    package func setValue(_ value: String, of id: UUID) {
        update(id) { $0.value = value }
    }

    /// Replaces a secret's stored value; an empty value leaves it as it is.
    package func setSecretValue(_ value: String, of id: UUID) async throws {
        guard !value.isEmpty, settings.variables.contains(where: { $0.id == id && $0.isSecret }) else { return }
        try await saveSecret(value, id)
        storedSecretIDs.insert(id)
        if settings.commandDiscovery.variables.contains(where: { $0.id == id }) { commandDiscoveryRevision += 1 }
    }

    /// Making a value secret moves it to the Keychain; making it plain again clears it, since a secret is never read back.
    package func setSecret(_ isSecret: Bool, of id: UUID) async throws {
        guard let variable = settings.variables.first(where: { $0.id == id }), variable.isSecret != isSecret else { return }
        if isSecret {
            if let value = variable.value, !value.isEmpty {
                try await saveSecret(value, id)
                storedSecretIDs.insert(id)
            }
            update(id) {
                $0.isSecret = true
                $0.value = nil
            }
        } else {
            try await deleteSecret(id)
            update(id) {
                $0.isSecret = false
                $0.value = ""
            }
        }
    }

    package func removeVariable(_ id: UUID) async throws {
        try await deleteSecret(id)
        settings.variables.removeAll { $0.id == id }
        save()
    }

    private func update(_ id: UUID, _ change: (inout PiLaunchSettings.Variable) -> Void) {
        guard let index = settings.variables.firstIndex(where: { $0.id == id }) else { return }
        change(&settings.variables[index])
        save()
    }

    private func saveSecret(_ value: String, _ id: UUID) async throws {
        try await credentials.save(value, for: secretKey(id))
    }

    private func deleteSecret(_ id: UUID) async throws {
        try await credentials.remove(secretKey(id))
        storedSecretIDs.remove(id)
    }

    private func secretKey(_ id: UUID) -> String {
        PiLaunchSettings.secretKey(id: id)
    }

    private func save() {
        preferences.piLaunchSettings = settings
    }
}
