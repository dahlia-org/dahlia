import AppKit
import DahliaFoundation

/// An app-wide preference stored on this Mac and shared by all accounts and windows.
package enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    package static let userDefaultsKey = "appAppearance"

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .system: L10n.followSystem
        case .light: L10n.lightMode
        case .dark: L10n.darkMode
        }
    }

    package var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}
