import DahliaFoundation
import Foundation

package extension ArtifactPresentationStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
