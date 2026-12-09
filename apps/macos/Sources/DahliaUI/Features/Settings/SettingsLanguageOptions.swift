import Foundation

package enum SettingsLanguageOptions {
    package static let automaticTranscription = "__automatic__"

    package static func locales(from enabledLocales: [Locale], including selectedIdentifier: String) -> [Locale] {
        var locales = enabledLocales
        if !locales.contains(where: { $0.identifier == selectedIdentifier }) {
            locales.append(Locale(identifier: selectedIdentifier))
        }
        return locales.sortedByLocalizedName()
    }

    package static func transcriptionSelection(localeIdentifier: String, detectsAutomatically: Bool) -> String {
        detectsAutomatically ? automaticTranscription : localeIdentifier
    }

    package static func resolvedTranscriptionSelection(
        _ selection: String,
        currentLocaleIdentifier: String
    ) -> (localeIdentifier: String, detectsAutomatically: Bool) {
        selection == automaticTranscription
            ? (currentLocaleIdentifier, true)
            : (selection, false)
    }
}
