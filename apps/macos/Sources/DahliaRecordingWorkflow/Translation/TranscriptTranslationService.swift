import DahliaFoundation
import Foundation
import Translation

package actor TranscriptTranslationService {
    package init() {}

    private struct LanguagePair: Hashable {
        package let sourceLanguageIdentifier: String
        package let targetLanguageIdentifier: String

        package init(sourceLanguageIdentifier: String, targetLanguageIdentifier: String) {
            self.sourceLanguageIdentifier = sourceLanguageIdentifier
            self.targetLanguageIdentifier = targetLanguageIdentifier
        }
    }

    private let logger = AppLogger(category: "TranscriptTranslation")
    private var availabilityStatuses: [LanguagePair: LanguageAvailability.Status] = [:]

    package func translate(
        _ text: String,
        from sourceLocaleIdentifier: String,
        to targetLanguageIdentifier: String
    ) async -> String? {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return nil }

        let sourceLanguage = Locale(identifier: sourceLocaleIdentifier).language
        let targetLanguage = Locale.Language(
            identifier: TranscriptTranslationLanguage.normalizedLanguageIdentifier(from: targetLanguageIdentifier)
        )
        guard await isSupportedLanguagePair(source: sourceLanguage, target: targetLanguage) else {
            return nil
        }

        let session = TranslationSession(installedSource: sourceLanguage, target: targetLanguage)

        do {
            let response = try await session.translate(trimmedText)
            return response.targetText.nilIfBlank
        } catch {
            logger.error("Translation failed \(AppLogger.fields(error))")
            return nil
        }
    }

    private func isSupportedLanguagePair(source: Locale.Language, target: Locale.Language) async -> Bool {
        let pair = LanguagePair(
            sourceLanguageIdentifier: source.maximalIdentifier,
            targetLanguageIdentifier: target.maximalIdentifier
        )

        if let availabilityStatus = availabilityStatuses[pair] {
            return availabilityStatus != .unsupported
        }

        let availability = LanguageAvailability()
        let status = await availability.status(from: source, to: target)
        availabilityStatuses[pair] = status
        if status == .unsupported {
            logger.error(
                "Translation is unsupported for \(pair.sourceLanguageIdentifier) -> \(pair.targetLanguageIdentifier)"
            )
        }
        return status != .unsupported
    }
}
