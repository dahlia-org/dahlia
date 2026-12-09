import DahliaFoundation
import Foundation

package extension SummaryHistoryStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
