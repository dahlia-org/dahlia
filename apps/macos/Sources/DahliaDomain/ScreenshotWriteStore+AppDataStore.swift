import DahliaFoundation
import Foundation

package extension ScreenshotWriteStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
