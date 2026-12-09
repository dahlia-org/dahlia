import DahliaDomain
import DahliaFoundation
import Foundation

package enum SetupTourPresentationPolicy {
    package static let userDefaultsKey = "setupTourPresentationVersion"
    package static let progressStepUserDefaultsKey = "setupTourProgressStep"
    package static let providerUserDefaultsKey = "setupTourProvider"
    package static let databricksProfileUserDefaultsKey = "setupTourDatabricksProfile"
    // Saved by releases with an account step; only cleared now.
    package static let accountConnectionIDUserDefaultsKey = "setupTourAccountConnectionID"
    package static let databricksConnectionIDUserDefaultsKey = "setupTourDatabricksConnectionID"
    package static let accountSelectionConfirmedUserDefaultsKey = "setupTourAccountSelectionConfirmed"
    /// Marks progress saved after the model provider step moved to the start of the tour.
    package static let modelProviderFirstUserDefaultsKey = "setupTourModelProviderFirst"
    package static let currentVersion = 1

    package static func shouldPresentAutomatically(
        storedVersion: Int,
        hasLoadedWorkspaces: Bool,
        hasRegisteredWorkspaces: Bool,
        hasSavedProgress: Bool = false
    ) -> Bool {
        // The completion flag lives in UserDefaults, which can outlive or be shared beyond the database.
        hasLoadedWorkspaces && (!hasRegisteredWorkspaces || (hasSavedProgress && storedVersion < currentVersion))
    }

    package static func markCompleted(in preferences: PreferencesAccess) {
        preferences.set(currentVersion, for: PreferenceKey<Int>(userDefaultsKey))
        clearProgress(in: preferences)
    }

    /// `nil` when nothing is saved or the saved step was removed, such as the account step.
    package static func restoredStep(in preferences: PreferencesAccess) -> SetupTourStep? {
        guard preferences.value(for: PreferenceKey<Int?>(progressStepUserDefaultsKey), default: nil) != nil else { return nil }
        return SetupTourStep(rawValue: preferences.value(for: PreferenceKey<Int>(progressStepUserDefaultsKey), default: 0))
    }

    package static func saveProgress(step: SetupTourStep, in preferences: PreferencesAccess) {
        preferences.set(step.rawValue, for: PreferenceKey<Int>(progressStepUserDefaultsKey))
        preferences.set(true, for: PreferenceKey<Bool>(modelProviderFirstUserDefaultsKey))
    }

    /// Progress saved by v0.29.0 or earlier, which asked for model providers after permissions.
    package static func hasProgressBeforeModelProviderMoved(in preferences: PreferencesAccess) -> Bool {
        hasSavedProgress(in: preferences) && preferences.value(for: PreferenceKey<Bool?>(modelProviderFirstUserDefaultsKey), default: nil) == nil
    }

    package static func saveProviderDraft(
        provider: AIAccountProvider,
        databricksProfile: String,
        in preferences: PreferencesAccess
    ) {
        preferences.set(provider.rawValue, for: PreferenceKey<String>(providerUserDefaultsKey))
        preferences.set(databricksProfile, for: PreferenceKey<String>(databricksProfileUserDefaultsKey))
    }

    package static func restoredProvider(in preferences: PreferencesAccess) -> AIAccountProvider? {
        preferences.value(for: PreferenceKey<String?>(providerUserDefaultsKey), default: nil).flatMap(AIAccountProvider.init(rawValue:))
    }

    package static func restoredDatabricksProfile(in preferences: PreferencesAccess) -> String {
        preferences.value(for: PreferenceKey<String>(databricksProfileUserDefaultsKey), default: "")
    }

    package static func hasSavedProgress(in preferences: PreferencesAccess) -> Bool {
        preferences.value(for: PreferenceKey<Int?>(progressStepUserDefaultsKey), default: nil) != nil
    }

    private static func clearProgress(in preferences: PreferencesAccess) {
        preferences.remove(for: PreferenceKey<String>(progressStepUserDefaultsKey))
        preferences.remove(for: PreferenceKey<String>(providerUserDefaultsKey))
        preferences.remove(for: PreferenceKey<String>(databricksProfileUserDefaultsKey))
        preferences.remove(for: PreferenceKey<String>(accountConnectionIDUserDefaultsKey))
        preferences.remove(for: PreferenceKey<String>(databricksConnectionIDUserDefaultsKey))
        preferences.remove(for: PreferenceKey<String>(accountSelectionConfirmedUserDefaultsKey))
        preferences.remove(for: PreferenceKey<String>(modelProviderFirstUserDefaultsKey))
    }
}

/// Injection adapters for existing callers; persistence is owned by the typed preference API above.
package extension SetupTourPresentationPolicy {
    static func markCompleted(in defaults: UserDefaults) { markCompleted(in: PreferencesAccess(defaults: defaults)) }
    static func restoredStep(in defaults: UserDefaults) -> SetupTourStep? { restoredStep(in: PreferencesAccess(defaults: defaults)) }
    static func saveProgress(step: SetupTourStep, in defaults: UserDefaults) { saveProgress(step: step, in: PreferencesAccess(defaults: defaults)) }
    static func hasProgressBeforeModelProviderMoved(in defaults: UserDefaults)
        -> Bool { hasProgressBeforeModelProviderMoved(in: PreferencesAccess(defaults: defaults)) }
    static func saveProviderDraft(provider: AIAccountProvider, databricksProfile: String, in defaults: UserDefaults) {
        saveProviderDraft(provider: provider, databricksProfile: databricksProfile, in: PreferencesAccess(defaults: defaults))
    }

    static func restoredProvider(in defaults: UserDefaults) -> AIAccountProvider? { restoredProvider(in: PreferencesAccess(defaults: defaults)) }
    static func restoredDatabricksProfile(in defaults: UserDefaults) -> String { restoredDatabricksProfile(in: PreferencesAccess(defaults: defaults))
    }

    static func hasSavedProgress(in defaults: UserDefaults) -> Bool { hasSavedProgress(in: PreferencesAccess(defaults: defaults)) }
}
