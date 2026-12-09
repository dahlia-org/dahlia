import DahliaFoundation
import SwiftUI

package struct BatchAutomaticLanguageDetectionNotice: View {
    package let locales: [Locale]
    package let displayLocale: Locale

    package var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.automaticDetectionMultilingualTitle)
                        .bold()
                    Text(L10n.automaticDetectionMultilingualDescription)
                }
            } icon: {
                Image(systemName: "character.bubble")
                    .dahliaFixedSymbol()
            }

            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.automaticDetectionLanguagesTitle)
                        .bold()
                    Text(languageNames)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: "text.badge.checkmark")
                    .dahliaFixedSymbol()
            }

            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.automaticDetectionProcessingTimeTitle)
                        .bold()
                    Text(L10n.automaticDetectionProcessingTimeDescription)
                }
            } icon: {
                Image(systemName: "clock")
                    .dahliaFixedSymbol()
            }
        }
        .font(.dahliaBody)
        .foregroundStyle(DahliaDesign.secondaryTextColor)
        .padding(.vertical, 4)
    }

    private var languageNames: String {
        let names = locales.map { locale in
            displayLocale.localizedString(forIdentifier: locale.identifier)
                ?? Locale.current.localizedString(forIdentifier: locale.identifier)
                ?? locale.identifier
        }
        guard !names.isEmpty else { return L10n.noAutomaticLanguageCandidates }
        return names.formatted(.list(type: .and).locale(displayLocale))
    }

}
