import DahliaDomain
import DahliaFoundation
import Observation
import SwiftUI

/// Presentation and runtime selection over the shared, typed preference contract.
@MainActor
@Observable
@dynamicMemberLookup
package final class AppSettings {
    package let restoreState = BackupRestoreState()
    package let values: AppPreferences
    package var preferences: PreferencesStore { values.preferences }

    package subscript<Value>(dynamicMember keyPath: KeyPath<AppPreferences, Value>) -> Value {
        values[keyPath: keyPath]
    }

    package subscript<Value>(dynamicMember keyPath: ReferenceWritableKeyPath<AppPreferences, Value>) -> Value {
        get { values[keyPath: keyPath] }
        set { values[keyPath: keyPath] = newValue }
    }

    package init(
        workspaceAISettings: WorkspaceAISettingsModel? = nil,
        workspaceSelection: WorkspaceSelection = WorkspaceSelection(),
        appearanceDefaults: UserDefaults? = nil,
        generalDefaults: UserDefaults? = nil,
        preferences: PreferencesStore? = nil,
        updateLocalization: @escaping @MainActor (AppLanguage) -> Void = { _ in }
    ) {
        self.injectedWorkspaceAISettings = workspaceAISettings
        self.workspaceSelection = workspaceSelection
        values = AppPreferences(
            appearanceDefaults: appearanceDefaults,
            generalDefaults: generalDefaults,
            preferences: preferences,
            updateLocalization: updateLocalization
        )
    }

    // MARK: - 外観

    private var appAppearanceRawValue: String {
        get { values.appearancePreferences.value(for: AppAppearance.userDefaultsKey, default: AppAppearance.system.rawValue) }
        set { values.appearancePreferences.set(newValue, for: AppAppearance.userDefaultsKey) }
    }

    package var appAppearance: AppAppearance {
        get { AppAppearance(rawValue: appAppearanceRawValue) ?? .system }
        set {
            appAppearanceRawValue = newValue.rawValue
            applyAppearance()
        }
    }

    package func applyAppearance() {
        NSApplication.shared.appearance = appAppearance.appearance
    }

    /// In the store `dahliaAppearance()` reads, which recolors open windows in place.
    package var appColorTheme: AppColorTheme {
        get { values.preferences.value(for: UIPreferenceKeys.colorTheme, default: .dahlia) }
        set { values.preferences.set(newValue, for: UIPreferenceKeys.colorTheme) }
    }

    // MARK: - ワークスペース（ランタイム状態）

    /// 現在開いているワークスペース。DB の `workspaces` テーブルから選択される。
    private let injectedWorkspaceAISettings: WorkspaceAISettingsModel?
    @ObservationIgnored private lazy var fallbackWorkspaceAISettings = WorkspaceAISettingsModel(
        workspaceSelection: workspaceSelection, setupDefaults: values.preferences.defaults
    )

    package var workspaceAISettings: WorkspaceAISettingsModel { injectedWorkspaceAISettings ?? fallbackWorkspaceAISettings }

    private let workspaceSelection: WorkspaceSelection

    package var currentWorkspace: WorkspaceRecord? {
        get { workspaceSelection.workspace }
        set { workspaceSelection.workspace = newValue }
    }

    /// 現在のワークスペースの URL。ワークスペース未選択時は nil。
    package var workspaceURL: URL? {
        currentWorkspace?.url
    }

    package var aiModelID: String {
        get { workspaceAISettings.summaryModelID }
        set { workspaceAISettings.summaryModelID = newValue }
    }

    package var aiReasoningEffort: String {
        get { workspaceAISettings.summaryReasoningEffort }
        set { workspaceAISettings.summaryReasoningEffort = newValue }
    }

    package var summaryDetailLevel: SummaryDetailLevel {
        get { workspaceAISettings.generationSettings.summary.detailLevel }
        set { workspaceAISettings.generationSettings.summary.style = SummaryStyle(detailLevel: newValue) }
    }
}
