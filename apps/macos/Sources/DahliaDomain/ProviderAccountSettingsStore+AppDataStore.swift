import DahliaFoundation
import Foundation

package extension ProviderAccountSettingsStore {
    nonisolated init(dbQueue: AppDataStore) {
        self.init(dbQueue: dbQueue.writer)
    }
}
