import DahliaFoundation
import Foundation

package extension ProviderAccountRegistry {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
