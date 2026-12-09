import DahliaFoundation
import Foundation

package extension AgentDirectoryStore {
    init(database: AppDataStore) {
        self.init(database: database.writer)
    }
}
