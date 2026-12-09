import DahliaFoundation
import Foundation

package extension AgentLearningStore {
    init(database: AppDataStore, preferences: PreferencesAccess = PreferencesAccess()) {
        self.init(database: database.writer, preferences: preferences)
    }
}
