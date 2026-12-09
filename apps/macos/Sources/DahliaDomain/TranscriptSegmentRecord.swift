import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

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
