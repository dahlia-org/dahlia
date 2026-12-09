import DahliaFoundation
import Foundation

package extension TranscriptPageLoader {
    init(dbQueue: AppDataStore) {
        self.init(dbQueue: dbQueue.writer)
    }
}
