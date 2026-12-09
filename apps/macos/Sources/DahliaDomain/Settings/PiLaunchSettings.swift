import DahliaFoundation
import Foundation

/// The environment variables the user adds to every Pi process the account starts, beneath the ones Dahlia sets, so
/// Dahlia's sign-ins and agent directory always win. Secret values stay in the Keychain and never return to the
/// settings screen.
package struct PiLaunchSettings: Codable, Equatable, Sendable {
    package struct Variable: Codable, Equatable, Identifiable, Sendable {
        package init(id: UUID, name: String, isSecret: Bool = false, value: String? = nil) {
            self.id = id
            self.name = name
            self.isSecret = isSecret
            self.value = value
        }

        package let id: UUID
        package var name: String
        package var isSecret = false
        /// nil for a secret, whose value is in the Keychain.
        package var value: String?
    }

    package init(variables: [Variable] = []) { self.variables = variables }

    package var variables: [Variable] = []

    package var commandDiscovery: Self {
        Self(variables: variables.filter { CommandLineToolLocator.discoveryEnvironmentNames.contains($0.name) })
    }

    package static func defaultsKey() -> String {
        defaultsKey(accountKey: AppAccount.key)
    }

    /// By the key of an account, including one that no longer exists, such as a Databricks account moved to the app's.
    package static func defaultsKey(accountKey: String) -> String {
        "piLaunch.\(accountKey)"
    }

    package static func secretKey(id: UUID, profile: DahliaRuntimeProfile = DahliaApplicationSupport.profile()) -> String {
        secretKey(accountKey: AppAccount.key, id: id, profile: profile)
    }

    package static func secretKey(accountKey: String, id: UUID, profile: DahliaRuntimeProfile = DahliaApplicationSupport.profile()) -> String {
        "piEnvironment.\(profile.rawValue).\(accountKey).\(id.uuidString.lowercased())"
    }

    package static func load(defaults: PreferencesAccess) -> Self {
        load(accountKey: AppAccount.key, defaults: defaults)
    }

    package static func load(accountKey: String, defaults: PreferencesAccess) -> Self {
        defaults.optionalValue(for: PreferenceKey<Data>(defaultsKey(accountKey: accountKey)))
            .flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    package func save(defaults: PreferencesAccess) {
        defaults.set(try? JSONEncoder().encode(self), for: PreferenceKey(Self.defaultsKey()))
    }

    /// Deletes the account's secret values from the Keychain when the account signs out or is removed. Blocks on the
    /// Keychain, so call it off MainActor.
    package static func removeSecrets(accountKey: String, defaults: PreferencesAccess) {
        for variable in load(accountKey: accountKey, defaults: defaults).variables where variable.isSecret {
            _ = KeychainService.delete(key: secretKey(accountKey: accountKey, id: variable.id))
        }
    }

    package static func isValidName(_ name: String) -> Bool {
        name.wholeMatch(of: /[A-Za-z_][A-Za-z0-9_]*/) != nil
    }

    /// Variables with a valid name and a non-empty value; `secret` reads a secret's value.
    package func environment(secret: (UUID) -> String?) -> [String: String] {
        variables.reduce(into: [:]) { environment, variable in
            guard Self.isValidName(variable.name),
                  let value = variable.isSecret ? secret(variable.id) : variable.value,
                  !value.isEmpty
            else { return }
            environment[variable.name] = value
        }
    }

    /// Resolves secrets off MainActor; use the same values for launch and its access checks.
    package func resolvedEnvironment(
        secret: (String) -> String? = { KeychainService.load(key: $0) }
    ) -> [String: String] {
        environment { secret(Self.secretKey(id: $0)) }
    }
}
