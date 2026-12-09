import DahliaFoundation
import Foundation

package extension CalendarEventWriteStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
