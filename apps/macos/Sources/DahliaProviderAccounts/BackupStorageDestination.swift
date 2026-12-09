import DahliaDomain
import DahliaFoundation
import Foundation

/// Where backups go besides this Mac: one provider account that offers storage, or none.
package enum BackupStorageDestination {
    package static let userDefaultsKey = "backupStorageAccount"
    /// Backups use this folder of the destination's storage; other data gets its own folder.
    package static let directory = "backup"

    package static func current(defaults: UserDefaults, directory: ProviderAccountDirectory) -> ProviderAccount? {
        current(preferences: PreferencesAccess(defaults: defaults), directory: directory)
    }

    package static func current(preferences: PreferencesAccess, directory: ProviderAccountDirectory) -> ProviderAccount? {
        guard let id = UUID(uuidString: preferences.value(for: PreferenceKey<String>(userDefaultsKey), default: "")) else { return nil }
        return directory.accounts.first { $0.connectionID == id && $0.capabilities.contains(.storage) }
    }

    package static func save(_ account: ProviderAccount?, defaults: UserDefaults) {
        save(account, preferences: PreferencesAccess(defaults: defaults))
    }

    package static func save(_ account: ProviderAccount?, preferences: PreferencesAccess) {
        let key = PreferenceKey<String>(userDefaultsKey)
        if let account { preferences.set(account.connectionID.uuidString, for: key) } else { preferences.remove(for: key) }
    }
}
