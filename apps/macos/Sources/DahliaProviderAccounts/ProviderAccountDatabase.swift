import DahliaDomain
import DahliaFoundation
import Foundation
import Synchronization

/// A root-owned connection capability. No provider can discover another graph's database.
package final class ProviderAccountDatabase: Sendable {
    private let queue = Mutex<(any WriteDatabase)?>(nil)
    package let directory: ProviderAccountDirectory

    package init(directory: ProviderAccountDirectory = ProviderAccountDirectory()) {
        self.directory = directory
    }

    package func didSaveConnections(_ connections: [DatabricksConnection]) {
        directory.setDatabricksConnections(connections)
    }

    package func configure(_ database: any WriteDatabase) {
        queue.withLock { $0 = database }
    }

    @Sendable package func current() -> (any WriteDatabase)? { queue.withLock { $0 } }

    package func settingsStore() throws -> ProviderAccountSettingsStore {
        guard let database = current() else { throw ProviderStorageError.authorizationRequired }
        return ProviderAccountSettingsStore(dbQueue: database, changes: directory.settingsChanges)
    }
}
