import DahliaFoundation
import Foundation
import GRDB

/// ミーティング要約を表す 値。
package struct SummaryRecord: Codable, Sendable {
    package var meetingId: UUID
    package var title: String
    package var createdAt: Date

    package init(
        meetingId: UUID,
        title: String,
        createdAt: Date
    ) {
        self.meetingId = meetingId
        self.title = title
        self.createdAt = createdAt
    }
}

extension SummaryRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "summaries"
}
