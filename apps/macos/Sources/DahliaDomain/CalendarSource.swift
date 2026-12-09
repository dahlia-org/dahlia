import DahliaFoundation
import Foundation

package enum CalendarSource: String, CaseIterable, Identifiable {
    case google
    case macOS

    package static let defaultEnabledSources: Set<CalendarSource> = [.google]
    package static let defaultEnabledSourcesJSON = "[\"google\"]"
    /// The app-wide choice saved before sources became per account; read only as each account's default.
    package nonisolated static let enabledSourcesUserDefaultsKey = "enabledCalendarSources"

    package nonisolated static var accountEnabledSourcesUserDefaultsKey: String {
        "\(enabledSourcesUserDefaultsKey).\(AppAccount.key)"
    }

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .google: L10n.googleCalendar
        case .macOS: L10n.macOSCalendar
        }
    }
}
