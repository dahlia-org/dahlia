import DahliaFoundation
import Foundation

package extension SearchDictionarySettingsStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
