import DahliaFoundation
import Foundation

package extension ChatThreadStore {
    init(dbQueue: AppDataStore) {
        self.init(dbQueue: dbQueue.writer)
    }
}
