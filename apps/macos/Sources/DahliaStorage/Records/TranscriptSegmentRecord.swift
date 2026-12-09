import DahliaFoundation
import Foundation
import GRDB

/// 文字起こしセグメントを表す 値。
package struct TranscriptSegmentRecord: Codable, Sendable {
    package var id: UUID
    package var meetingId: UUID
    package var sessionId: UUID?
    package var startTime: Date
    package var endTime: Date?
    package var translatedText: String?
    package var isConfirmed = true
    package var createdAt: Date?
    package var audioSource: String?
    package var speakerLabel: String?
    package var audioFeatureVersion: Int?
    package var audioActiveRmsDecibels: Double?
    package var audioMedianPitchHertz: Double?
    package var audioVoicedFrameRatio: Double?
    package var audioPitchSpreadHertz: Double?
    package enum CodingKeys: String, CodingKey {
        case id, meetingId, sessionId, translatedText, createdAt, audioSource, speakerLabel
        case startTime = "startedAt"
        case endTime = "endedAt"
        case audioFeatureVersion, audioActiveRmsDecibels, audioMedianPitchHertz, audioVoicedFrameRatio, audioPitchSpreadHertz
    }

    package init(
        id: UUID,
        meetingId: UUID,
        sessionId: UUID? = nil,
        startTime: Date,
        endTime: Date? = nil,
        translatedText: String? = nil,
        isConfirmed: Bool = true,
        createdAt: Date? = nil,
        audioSource: String? = nil,
        speakerLabel: String? = nil,
        audioFeatureVersion: Int? = nil,
        audioActiveRmsDecibels: Double? = nil,
        audioMedianPitchHertz: Double? = nil,
        audioVoicedFrameRatio: Double? = nil,
        audioPitchSpreadHertz: Double? = nil
    ) {
        self.id = id
        self.meetingId = meetingId
        self.sessionId = sessionId
        self.startTime = startTime
        self.endTime = endTime
        self.translatedText = translatedText
        self.isConfirmed = isConfirmed
        self.createdAt = createdAt
        self.audioSource = audioSource
        self.speakerLabel = speakerLabel
        self.audioFeatureVersion = audioFeatureVersion
        self.audioActiveRmsDecibels = audioActiveRmsDecibels
        self.audioMedianPitchHertz = audioMedianPitchHertz
        self.audioVoicedFrameRatio = audioVoicedFrameRatio
        self.audioPitchSpreadHertz = audioPitchSpreadHertz
    }
}

extension TranscriptSegmentRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "transcript_segments"
}

package extension TranscriptSegmentRecord {
    /// TranscriptSegment から TranscriptSegmentRecord を生成する。
    init(from segment: TranscriptSegment, meetingId: UUID, defaultSessionId: UUID? = nil) {
        self.init(
            id: segment.id,
            meetingId: meetingId,
            sessionId: segment.sessionId ?? defaultSessionId,
            startTime: segment.startTime,
            endTime: segment.endTime,
            translatedText: segment.translatedText,
            isConfirmed: segment.isConfirmed,
            createdAt: segment.createdAt,
            audioSource: segment.audioSource,
            speakerLabel: segment.speakerLabel,
            audioFeatureVersion: segment.audioFeatures?.version,
            audioActiveRmsDecibels: segment.audioFeatures?.activeRmsDecibels,
            audioMedianPitchHertz: segment.audioFeatures?.medianPitchHertz,
            audioVoicedFrameRatio: segment.audioFeatures?.voicedFrameRatio,
            audioPitchSpreadHertz: segment.audioFeatures?.pitchSpreadHertz
        )
    }

    var audioFeatures: TranscriptAudioFeatures? {
        guard let audioFeatureVersion,
              let audioVoicedFrameRatio else { return nil }
        return TranscriptAudioFeatures(
            version: audioFeatureVersion,
            activeRmsDecibels: audioActiveRmsDecibels,
            medianPitchHertz: audioMedianPitchHertz,
            voicedFrameRatio: audioVoicedFrameRatio,
            pitchSpreadHertz: audioPitchSpreadHertz
        )
    }

    static func updateTranslatedText(
        _ translatedText: String?,
        id: UUID,
        in db: Database
    ) throws {
        try db.execute(
            sql: "UPDATE transcript_segments SET translatedText = ? WHERE id = ?",
            arguments: [translatedText, id]
        )
    }
}
