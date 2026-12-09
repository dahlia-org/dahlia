import DahliaFoundation
import Foundation

package extension BatchTranscriptionPersistenceStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
