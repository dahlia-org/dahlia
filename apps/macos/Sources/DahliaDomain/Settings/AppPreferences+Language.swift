import DahliaFoundation
import Foundation

package extension AppPreferences {

    // MARK: - 表示言語

    var appLanguageRawValue: String {
        get { preferences.value(for: PreferenceKeys.appLanguageRawValue, default: AppLanguage.system.rawValue) }
        set {
            preferences.set(newValue, for: PreferenceKeys.appLanguageRawValue)
            updateLocalization(AppLanguage(rawValue: newValue) ?? .system)
        }
    }

    var appLanguage: AppLanguage {
        get { AppLanguage(rawValue: appLanguageRawValue) ?? .system }
        set { appLanguageRawValue = newValue.rawValue }
    }

}
