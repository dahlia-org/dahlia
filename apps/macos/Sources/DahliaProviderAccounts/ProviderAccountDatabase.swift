import DahliaDomain
import Foundation
import Synchronization

/// A root-owned connection capability. No provider can discover another graph's database.
package final class ProviderAccountDatabase: Sendable {
    private let queue = Mutex<AppDataStore?>(nil)
    package let directory: ProviderAccountDirectory

    package init(directory: ProviderAccountDirectory = ProviderAccountDirectory()) {
        self.directory = directory
    }

    package func didSaveConnections(_ connections: [DatabricksConnection]) {
        directory.setDatabricksConnections(connections)
    }

    package func configure(_ database: AppDataStore) {
        queue.withLock { $0 = database }
    }

    @Sendable package func current() -> AppDataStore? { queue.withLock { $0 } }

    package func repository() throws -> MeetingRepository {
        guard let database = current() else { throw ProviderStorageError.authorizationRequired }
        return MeetingRepository(dbQueue: database)
    }
}
