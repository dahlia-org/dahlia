import DahliaFoundation
import Foundation

package extension WorkspaceTransferStore {
    nonisolated init(dbQueue: AppDataStore) {
        self.init(dbQueue: dbQueue.writer)
    }
}
