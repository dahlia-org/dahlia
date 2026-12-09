import DahliaFoundation
import Foundation

package extension DocumentPersistence {
    init(dbQueue: AppDataStore, coreScriptURL: URL?) {
        self.init(dbQueue: dbQueue.writer, coreScriptURL: coreScriptURL)
    }
}
