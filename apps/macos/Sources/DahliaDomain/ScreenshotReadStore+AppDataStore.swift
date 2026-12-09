import DahliaFoundation
import Foundation

package extension ScreenshotReadStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
