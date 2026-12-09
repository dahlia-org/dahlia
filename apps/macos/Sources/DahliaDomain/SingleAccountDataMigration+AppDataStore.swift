import DahliaFoundation
import Foundation

package extension SingleAccountDataMigration {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
