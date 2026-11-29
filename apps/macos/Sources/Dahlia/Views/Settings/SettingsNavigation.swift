import Foundation

enum SettingsNavigation {
    static let selectedCategoryDefaultsKey = "settingsSelectedCategory"

    static func savedSelection(in defaults: UserDefaults = .standard) -> SettingsCategory {
        visibleSelection(savedCategory(in: defaults))
    }

    /// Keep legacy aliases until their detail tab or processing step has been selected.
    static func savedCategory(in defaults: UserDefaults = .standard) -> SettingsCategory {
        defaults.string(forKey: selectedCategoryDefaultsKey)
            .flatMap(SettingsCategory.init(rawValue:)) ?? .general
    }

    static func saveSelection(_ selection: SettingsCategory, in defaults: UserDefaults = .standard) {
        defaults.set(visibleSelection(selection).rawValue, forKey: selectedCategoryDefaultsKey)
    }

    static func visibleSelection(_ selection: SettingsCategory) -> SettingsCategory {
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
