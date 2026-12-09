import DahliaFoundation
import Foundation
import GRDB

package struct MeetingConversationMetricsRecord: Codable, Sendable {
    package var meetingId: UUID
    package var calculationVersion: Int
    package var inputFingerprint: String
    package var recordingDuration: TimeInterval
    package var unionSpeechDuration: TimeInterval
    package var overlapDuration: TimeInterval
    package var usesLegacyTimelineFallback: Bool
    package var computedAt: Date

    package init(
        meetingId: UUID,
        calculationVersion: Int,
        inputFingerprint: String,
        recordingDuration: TimeInterval,
        unionSpeechDuration: TimeInterval,
        overlapDuration: TimeInterval,
        usesLegacyTimelineFallback: Bool,
        computedAt: Date
    ) {
        self.meetingId = meetingId
        self.calculationVersion = calculationVersion
        self.inputFingerprint = inputFingerprint
        self.recordingDuration = recordingDuration
        self.unionSpeechDuration = unionSpeechDuration
        self.overlapDuration = overlapDuration
        self.usesLegacyTimelineFallback = usesLegacyTimelineFallback
        self.computedAt = computedAt
    }
}

extension MeetingConversationMetricsRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "meeting_conversation_metrics"
}
