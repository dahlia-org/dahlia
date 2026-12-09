import DahliaFoundation

package enum AppearanceSettingsTab: String, CaseIterable, Identifiable {
    case general
    case menuBar

    package var id: Self { self }

    package var label: String {
        switch self {
        case .general: L10n.general
        case .menuBar: L10n.appearanceMenuBar
        }
    }
}
