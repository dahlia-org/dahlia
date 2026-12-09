import DahliaFoundation

package struct AppLanguageSelectionDraft {
    package var scope: AppLanguageScope
    package var enabledLanguageIdentifiers: Set<String>

    package var isValid: Bool {
        scope == .all || !enabledLanguageIdentifiers.isEmpty
    }

    package func commit(_ apply: (AppLanguageScope, Set<String>) -> Void) {
        guard isValid else { return }
        apply(scope, enabledLanguageIdentifiers)
    }

}
