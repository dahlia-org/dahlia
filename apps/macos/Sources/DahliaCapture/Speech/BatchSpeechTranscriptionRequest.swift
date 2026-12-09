import DahliaFoundation
import Foundation

package struct BatchSpeechTranscriptionRequest: Sendable {
    package let audioURL: URL
    package let startFrame: Int64
    package let frameCount: Int64
    package let recordedLocaleIdentifiers: [String]
    package let supportedLocales: [Locale]
    package let automaticLanguageCandidateLocales: [Locale]?
    /// `nil` means unrestricted Whisper detection; a non-nil set contains canonical
    /// Whisper language codes and is never interpreted as a preference order.
    package let allowedLanguageIdentifiers: Set<String>?

    package init(
        audioURL: URL,
        startFrame: Int64,
        frameCount: Int64,
        recordedLocaleIdentifiers: [String],
        supportedLocales: [Locale],
        automaticLanguageCandidateLocales: [Locale]? = nil,
        allowedLanguageIdentifiers: Set<String>? = nil
    ) {
        self.audioURL = audioURL
        self.startFrame = startFrame
        self.frameCount = frameCount
        self.recordedLocaleIdentifiers = recordedLocaleIdentifiers
        self.supportedLocales = supportedLocales
        self.automaticLanguageCandidateLocales = automaticLanguageCandidateLocales
        self.allowedLanguageIdentifiers = allowedLanguageIdentifiers
    }
}
