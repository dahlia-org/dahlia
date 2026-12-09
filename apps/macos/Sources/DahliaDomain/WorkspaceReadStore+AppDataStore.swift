import DahliaFoundation
import Foundation

package extension WorkspaceReadStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
