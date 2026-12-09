import DahliaFoundation
import Foundation

package extension RecordingProcessingStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
