import DahliaFoundation
import Foundation

package extension SummaryExecutionStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
