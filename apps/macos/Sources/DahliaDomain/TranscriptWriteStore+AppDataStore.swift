import DahliaFoundation
import Foundation

package extension TranscriptWriteStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
