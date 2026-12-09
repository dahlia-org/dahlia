import DahliaFoundation
import Foundation

package extension RecordingSessionWriteStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
