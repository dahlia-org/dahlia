import DahliaCapture
import DahliaDomain
import Foundation
import WhisperKit

package enum AppLanguageCatalog {
    package static func load() async -> [AppLanguageSelection] {
        async let speechLocales = SpeechSupportedLocales.load()
        let identifiers = await speechLocales.map(\.identifier)
            + Array(Constants.languageCodes)
        return Set(identifiers.compactMap(AppLanguageSelection.canonicalIdentifier))
            .map(AppLanguageSelection.init(id:))
            .sorted {
                $0.displayName().compare($1.displayName(), locale: .current) == .orderedAscending
            }
    }
}
