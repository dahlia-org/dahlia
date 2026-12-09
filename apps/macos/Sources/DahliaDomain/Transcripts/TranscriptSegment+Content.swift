import DahliaFoundation
import Foundation

package extension TranscriptSegment {
    init(from record: TranscriptContent) {
        self.init(
            id: record.id, sessionId: record.sessionId,
            startTime: record.startTime, endTime: record.endTime,
            text: record.text, translatedText: record.translatedText,
            isConfirmed: record.isConfirmed, audioSource: record.audioSource,
            speakerLabel: record.speakerLabel, audioFeatures: record.audioFeatures,
            createdAt: record.createdAt
        )
        createdAt = record.createdAt
    }
}
