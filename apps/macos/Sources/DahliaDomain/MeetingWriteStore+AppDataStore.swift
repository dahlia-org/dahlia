import DahliaFoundation
import Foundation

package extension MeetingWriteStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
