import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package actor TranscriptPageLoader {
    private let store: MeetingReadStore

    package init(dbQueue: any WriteDatabase) {
        store = MeetingReadStore(database: dbQueue)
    }

    package func load(
        meetingId: UUID,
        direction: TranscriptPageDirection,
        limit: Int
    ) throws -> TranscriptWindow {
        try store.fetchTranscriptPage(
            forMeetingId: meetingId,
            direction: direction,
            limit: limit
        )
    }
}
