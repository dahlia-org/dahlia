import Foundation

package enum AppLanguageScope: String, CaseIterable, Codable, Identifiable, Sendable {
    case all
    case selected

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .all: L10n.allSupportedLanguages
        case .selected: L10n.selectedLanguages
        }
    }
}

package typealias TranscriptionLanguageScope = AppLanguageScope
