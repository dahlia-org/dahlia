import DahliaFoundation
import Foundation
@testable import Dahlia
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct AppSettingsLocalizationTests {
        @Test(arguments: [AppLanguage.ja, .en, .system])
        func savedLanguageAndChangesUseTheInjectedLocalizationOwner(language: AppLanguage) throws {
            let suite = "AppSettingsLocalizationTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(language.rawValue, forKey: AppLanguage.userDefaultsKey)
            var applied: [AppLanguage] = []
            let settings = AppSettings(appearanceDefaults: defaults, generalDefaults: defaults, updateLocalization: { applied.append($0) })
            #expect(applied == [language])
            #expect(PreferencesStore.appLanguage(defaults: defaults) == language)
            settings.appLanguage = .en
            #expect(applied == [language, .en])
            #expect(defaults.string(forKey: AppLanguage.userDefaultsKey) == "en")
            settings.appLanguageRawValue = "unknown-released-value"
            #expect(applied.last == .system)
            #expect(PreferencesStore.appLanguage(defaults: defaults) == .system)
        }
    }
#endif
