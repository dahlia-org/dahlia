import DahliaFoundation
import Foundation

package extension ProjectStore {
    init(dbQueue: AppDataStore) {
        self.init(dbQueue: dbQueue.writer)
    }
}
