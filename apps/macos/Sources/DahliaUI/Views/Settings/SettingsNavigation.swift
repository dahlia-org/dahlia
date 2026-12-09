import DahliaDomain
import Foundation

package enum SettingsNavigation {
    package static let selectedCategoryDefaultsKey = "settingsSelectedCategory"

    package static func savedSelection(in defaults: UserDefaults) -> SettingsCategory {
        visibleSelection(savedCategory(in: defaults))
    }

    /// Keep legacy aliases until their detail tab or processing step has been selected.
    package static func savedCategory(in defaults: UserDefaults) -> SettingsCategory {
        defaults.string(forKey: selectedCategoryDefaultsKey)
            .flatMap(SettingsCategory.init(rawValue:)) ?? .general
    }

    package static func saveSelection(_ selection: SettingsCategory, in defaults: UserDefaults) {
        defaults.set(visibleSelection(selection).rawValue, forKey: selectedCategoryDefaultsKey)
    }

    package static func visibleSelection(_ selection: SettingsCategory) -> SettingsCategory {
        switch selection {
        case .language:
            .general
        case .dahliaAccounts, .macInference, .instructions:
            .agents
        case .accountsAndWorkspaces:
            .modelProvider
        case .workspacePreferences:
            .workspace
        case .eventDisplay:
            .calendar
        case .transcription, .recordingStopDetection, .liveSubtitles, .screenshots, .accountPreferences, .aiSummary:
            .meetings
        default:
            selection
        }
    }
}
