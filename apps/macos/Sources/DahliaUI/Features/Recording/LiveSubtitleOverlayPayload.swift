import DahliaFoundation
import Foundation

/// The latest live captions the overlay shows. Only the newest `count` entries exist here; the full session history
/// stays in `LiveCaptionStore` and the transcript tab.
package struct LiveSubtitleOverlayPayload: Equatable {
    package struct Entry: Identifiable, Equatable {
        package let id: UUID
        package let primaryText: String
        package let secondaryText: String?
        package let isConfirmed: Bool

        package init(id: UUID, primaryText: String, secondaryText: String? = nil, isConfirmed: Bool) {
            self.id = id
            self.primaryText = primaryText
            self.secondaryText = secondaryText
            self.isConfirmed = isConfirmed
        }
    }

    package let entries: [Entry]

    package struct Configuration: Equatable {
        package let sourceMode: LiveSubtitleSourceMode
        package let showsTranslation: Bool

        package init(
            sourceMode: LiveSubtitleSourceMode,
            transcriptionLocaleIdentifier: String,
            translationEnabled: Bool,
            targetLanguageIdentifier: String
        ) {
            self.sourceMode = sourceMode
            showsTranslation = translationEnabled && TranscriptTranslationLanguage.shouldTranslate(
                transcriptionLocaleIdentifier: transcriptionLocaleIdentifier,
                targetLanguageIdentifier: targetLanguageIdentifier
            )
        }
    }

    /// Scans back from the newest segment and stops after `count` shown entries.
    package static func latest(
        from segments: [TranscriptSegment],
        configuration: Configuration,
        count: Int
    ) -> Self? {
        var entries: [Entry] = []
        for segment in segments.reversed() where entries.count < max(1, count) {
            guard configuration.sourceMode.includesAudioSource(segment.audioSource),
                  let primaryText = segment.displayText.nilIfBlank else { continue }
            entries.append(Entry(
                id: segment.id,
                primaryText: primaryText,
                secondaryText: configuration.showsTranslation ? segment.displayTranslatedText : nil,
                isConfirmed: segment.isConfirmed
            ))
        }
        return entries.isEmpty ? nil : Self(entries: entries.reversed())
    }

    package static func latest(
        from segments: [TranscriptSegment],
        sourceMode: LiveSubtitleSourceMode = .defaultMode,
        transcriptionLocaleIdentifier: String,
        translationEnabled: Bool,
        targetLanguageIdentifier: String,
        visibleEntryCount: Int
    ) -> Self? {
        latest(
            from: segments,
            configuration: Configuration(
                sourceMode: sourceMode,
                transcriptionLocaleIdentifier: transcriptionLocaleIdentifier,
                translationEnabled: translationEnabled,
                targetLanguageIdentifier: targetLanguageIdentifier
            ),
            count: visibleEntryCount
        )
    }

    package init(entries: [Entry]) {
        self.entries = entries
    }
}
