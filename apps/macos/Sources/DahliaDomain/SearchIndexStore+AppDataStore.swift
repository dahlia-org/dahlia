import DahliaFoundation
import Foundation

package extension SearchIndexStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
