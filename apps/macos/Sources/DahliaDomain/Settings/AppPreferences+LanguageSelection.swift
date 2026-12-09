import DahliaFoundation
import Foundation

package extension AppPreferences {

    // MARK: - 表示言語設定

    /// デフォルトで有効にする言語識別子のJSON。
    nonisolated static let defaultEnabledLanguageIdentifiers: Set = ["en", "ja"]
    nonisolated static let defaultEnabledLanguagesJSON = "[\"en\",\"ja\"]"

    /// 空文字は旧設定を表し、既存の言語集合から範囲を推定する。
    var appLanguageScopeRawValue: String {
        get { preferences.value(for: PreferenceKeys.appLanguageScopeRawValue, default: AppLanguageScope.selected.rawValue) }
        set { preferences.set(newValue, for: PreferenceKeys.appLanguageScopeRawValue) }
    }

    var appLanguageScope: AppLanguageScope {
        get { AppLanguageScope(rawValue: appLanguageScopeRawValue) ?? .selected }
        set { appLanguageScopeRawValue = newValue.rawValue }
    }

    var enabledLanguageIdentifiersJSON: String {
        get { preferences.value(for: PreferenceKeys.enabledLanguageIdentifiersJSON, default: Self.defaultEnabledLanguagesJSON) }
        set { preferences.set(newValue, for: PreferenceKeys.enabledLanguageIdentifiersJSON) }
    }

    var enabledLanguageIdentifiers: Set<String> {
        get { preferences.read { Self.enabledLanguageIdentifiers(in: $0) } }
        set { enabledLanguageIdentifiersJSON = Self.encodedLanguageIdentifiers(newValue) }
    }

    func isLanguageEnabled(_ identifier: String) -> Bool {
        appLanguageScope == .all
            || AppLanguageSelection.canonicalIdentifier(from: identifier).map(enabledLanguageIdentifiers.contains) == true
    }

    nonisolated static func enabledLanguageIdentifiers(in defaults: PreferencesAccess) -> Set<String> {
        guard let encoded = defaults.string(for: PreferenceKey(enabledLanguageIdentifiersUserDefaultsKey)),
              let data = encoded.data(using: .utf8),
              let identifiers = try? JSONDecoder().decode([String].self, from: data) else {
            return defaultEnabledLanguageIdentifiers
        }
        return Set(identifiers.compactMap(AppLanguageSelection.canonicalIdentifier))
    }

    nonisolated static func migrateAppLanguageSettings(in defaults: PreferencesAccess) {
        guard defaults.optionalValue(for: PreferenceKey<Any>(appLanguageScopeUserDefaultsKey)) == nil else { return }
        let legacyEncodedIdentifiers = defaults.string(for: PreferenceKey("enabledLocaleIdentifiers"))
        let legacyIdentifiers = legacyEncodedIdentifiers
            .flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        let identifiers = Set(legacyIdentifiers.compactMap(AppLanguageSelection.canonicalIdentifier))
        let legacyScope = defaults.string(for: PreferenceKey(transcriptionLanguageScopeUserDefaultsKey))
        let legacySelectionForScope = legacyEncodedIdentifiers == nil
            ? Set(["en_US", "ja_JP"])
            : Set(legacyIdentifiers)
        let scope = resolvedTranscriptionLanguageScope(
            storedRawValue: legacyScope ?? "",
            enabledLocaleIdentifiers: legacySelectionForScope
        )
        defaults.set(scope.rawValue, for: PreferenceKey(appLanguageScopeUserDefaultsKey))
        defaults.set(
            encodedLanguageIdentifiers(identifiers.isEmpty ? defaultEnabledLanguageIdentifiers : identifiers),
            for: PreferenceKey(enabledLanguageIdentifiersUserDefaultsKey)
        )
    }

    nonisolated static func encodedLanguageIdentifiers(_ identifiers: Set<String>) -> String {
        let data = try? JSONEncoder().encode(identifiers.sorted())
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? defaultEnabledLanguagesJSON
    }

    nonisolated static func resolvedTranscriptionLanguageScope(
        storedRawValue: String,
        enabledLocaleIdentifiers: Set<String>
    ) -> TranscriptionLanguageScope {
        if let storedScope = TranscriptionLanguageScope(rawValue: storedRawValue) {
            return storedScope
        }
        return enabledLocaleIdentifiers.isEmpty ? .all : .selected
    }

}
