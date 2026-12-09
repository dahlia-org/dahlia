import DahliaFoundation

package enum AgentSettingsTab: String, CaseIterable, Identifiable {
    case general
    case packages
    case security

    package var id: Self { self }

    package var label: String {
        switch self {
        case .general: L10n.agentPiAndChatTab
        case .packages: L10n.agentPackages
        case .security: L10n.agentSecurity
        }
    }
}
