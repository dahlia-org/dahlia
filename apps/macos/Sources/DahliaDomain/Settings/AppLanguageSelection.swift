import DahliaFoundation
import Foundation

package struct AppLanguageSelection: Identifiable, Equatable, Hashable, Sendable {
    package let id: String

    package func displayName(locale: Locale = .current) -> String {
        let parts = id.split(separator: "-", maxSplits: 1).map(String.init)
        let language = locale.localizedString(forLanguageCode: parts[0]) ?? parts[0]
        guard parts.count == 2 else { return language }
        let script = locale.localizedString(forScriptCode: parts[1]) ?? parts[1]
        return "\(language)（\(script)）"
    }

    package static func canonicalIdentifier(from identifier: String) -> String? {
        AppLanguageIdentifier.canonicalIdentifier(from: identifier)
    }

    package static func selectedIdentifiers(
        from supportedIdentifiers: [String],
        defaults: PreferencesAccess
    ) -> [String] {
        let scope = AppLanguageScope(
            rawValue: defaults.string(for: PreferenceKey(AppPreferences.appLanguageScopeUserDefaultsKey)) ?? ""
        ) ?? .selected
        guard scope == .selected else { return supportedIdentifiers }
        let selected = AppPreferences.enabledLanguageIdentifiers(in: defaults)
        return supportedIdentifiers.filter {
            canonicalIdentifier(from: $0).map(selected.contains) == true
        }
    }

    package static func updating(
        _ identifiers: Set<String>,
        identifier: String,
        isEnabled: Bool
    ) -> Set<String> {
        if isEnabled { return identifiers.union([identifier]) }
        guard identifiers.count > 1 else { return identifiers }
        return identifiers.subtracting([identifier])
    }

    package init(id: String) {
        self.id = id
    }
}
