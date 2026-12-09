import DahliaFoundation
import Foundation

package extension MeetingReadStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
