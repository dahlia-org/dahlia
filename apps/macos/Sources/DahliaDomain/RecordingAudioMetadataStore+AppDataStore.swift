import DahliaFoundation
import Foundation

package extension RecordingAudioMetadataStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
