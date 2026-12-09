import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct TranscriptionLanguagePicker: View {
    @Environment(AppSettings.self) private var settings
    package let supportedLocales: [Locale]

    package var body: some View {
        DahliaMenuPicker(
            title: L10n.transcriptionLanguage,
            description: L10n.appleSpeechSettingsScopeDescription,
            selection: selection,
            options: [SettingsLanguageOptions.automaticTranscription] + SettingsLanguageOptions.locales(
                from: supportedLocales.filter { settings.values.isLanguageEnabled($0.identifier) },
                including: settings.transcriptionLocale
            ).map(\.identifier)
        ) { identifier in
            identifier == SettingsLanguageOptions.automaticTranscription
                ? L10n.auto
                : Locale(identifier: identifier).localizedString(forIdentifier: identifier) ?? identifier
        }
    }

    private var selection: Binding<String> {
        Binding(
            get: {
                SettingsLanguageOptions.transcriptionSelection(
                    localeIdentifier: settings.transcriptionLocale,
                    detectsAutomatically: settings.automaticTranscriptionLanguageDetectionEnabled
                )
            },
            set: { selection in
                let resolved = SettingsLanguageOptions.resolvedTranscriptionSelection(
                    selection,
                    currentLocaleIdentifier: settings.transcriptionLocale
                )
                settings.transcriptionLocale = resolved.localeIdentifier
                settings.automaticTranscriptionLanguageDetectionEnabled = resolved.detectsAutomatically
            }
        )
    }
}
