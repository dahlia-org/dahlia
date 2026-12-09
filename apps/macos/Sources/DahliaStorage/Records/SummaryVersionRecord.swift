import DahliaFoundation
import Foundation
import GRDB

package struct SummaryVersionRecord: Codable, Sendable {
    package var meetingId: UUID
    package var version: Int
    package var title: String
    package var document: String
    package var savedAt: Date
    package var isCurrent: Bool

    package init(
        meetingId: UUID,
        version: Int,
        title: String,
        document: String,
        savedAt: Date,
        isCurrent: Bool
    ) {
        self.meetingId = meetingId
        self.version = version
        self.title = title
        self.document = document
        self.savedAt = savedAt
        self.isCurrent = isCurrent
    }
}

extension SummaryVersionRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "summary_versions"
}
