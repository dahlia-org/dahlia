import DahliaFoundation
import Foundation

package extension MeetingCanvasPresentationStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
