import DahliaFoundation
import Foundation

package extension MeetingRepository {
    // SwiftFormat orders convenience before nonisolated; SwiftLint requires the reverse.
    // swiftformat:disable:next modifierOrder
    nonisolated convenience init(dbQueue: AppDataStore) {
        self.init(dbQueue: dbQueue.writer)
    }
}
