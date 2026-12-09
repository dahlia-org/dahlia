import DahliaDomain
import DahliaFoundation
import SwiftUI

/// The language of the recognizer that runs during recording. Live subtitles and the live transcript draft share that
/// recognizer, so every settings entry point uses this one control.
package struct LiveTranscriptionLanguagePicker: View {
    @Environment(AppSettings.self) private var settings
    package let supportedLocales: [Locale]

    package var body: some View {
        DahliaMenuPicker(
            title: L10n.liveTranscriptionLanguage,
            description: L10n.liveTranscriptionLanguageDescription,
            selection: Bindable(settings).liveSubtitleLocale,
            options: SettingsLanguageOptions.locales(
                from: supportedLocales.filter { settings.values.isLanguageEnabled($0.identifier) },
                including: settings.liveSubtitleLocale
            ).map(\.identifier)
        ) { identifier in
            Locale(identifier: identifier).localizedString(forIdentifier: identifier) ?? identifier
        }
    }

}
