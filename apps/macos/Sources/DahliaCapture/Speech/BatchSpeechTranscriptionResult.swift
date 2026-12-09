import DahliaFoundation
import Foundation

package struct BatchSpeechTranscriptionResult: Sendable {
    package let segments: [TranscriptSegment]
    package let localeIdentifier: String
    package let languageFallback: BatchLanguageFallback?
    package init(segments: [TranscriptSegment], localeIdentifier: String, languageFallback: BatchLanguageFallback? = nil) {
        self.segments = segments
        self.localeIdentifier = localeIdentifier
        self.languageFallback = languageFallback
    }

}
