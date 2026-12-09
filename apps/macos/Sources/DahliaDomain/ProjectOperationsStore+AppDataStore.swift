import DahliaFoundation
import Foundation

package extension ProjectOperationsStore {
    nonisolated init(dbQueue: AppDataStore) {
        self.init(dbQueue: dbQueue.writer)
    }
}
