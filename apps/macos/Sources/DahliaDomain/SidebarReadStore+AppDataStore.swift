import DahliaFoundation
import Foundation

package extension SidebarReadStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
