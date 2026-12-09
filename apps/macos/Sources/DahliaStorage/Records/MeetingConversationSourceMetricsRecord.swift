import DahliaFoundation
import Foundation
import GRDB

package struct MeetingConversationSourceMetricsRecord: Codable, Sendable {
    package var meetingId: UUID
    package var source: RecordingAudioSource
    package var speechDuration: TimeInterval
    package var normalizedCharacterCount: Int
    package var segmentCount: Int
    package var unmeasurableSegmentCount: Int

    package init(
        meetingId: UUID,
        source: RecordingAudioSource,
        speechDuration: TimeInterval,
        normalizedCharacterCount: Int,
        segmentCount: Int,
        unmeasurableSegmentCount: Int
    ) {
        self.meetingId = meetingId
        self.source = source
        self.speechDuration = speechDuration
        self.normalizedCharacterCount = normalizedCharacterCount
        self.segmentCount = segmentCount
        self.unmeasurableSegmentCount = unmeasurableSegmentCount
    }
}

extension MeetingConversationSourceMetricsRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "meeting_conversation_source_metrics"
}
