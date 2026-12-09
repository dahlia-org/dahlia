import DahliaFoundation
import Foundation

package extension LiveCanvasReadStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
