import DahliaFoundation
import Foundation

package extension MeetingAccessStore {
    convenience init(database: AppDataStore, workspaceID: UUID) {
        self.init(database: database.writer, workspaceID: workspaceID)
    }
}
