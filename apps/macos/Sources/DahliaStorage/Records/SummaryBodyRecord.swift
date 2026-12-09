import DahliaFoundation
import Foundation
import GRDB

package struct SummaryBodyRecord: Codable, Sendable {
    package var meetingId: UUID
    package var document: String

    package init(
        meetingId: UUID,
        document: String
    ) {
        self.meetingId = meetingId
        self.document = document
    }
}

extension SummaryBodyRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "summary_bodies"
}
