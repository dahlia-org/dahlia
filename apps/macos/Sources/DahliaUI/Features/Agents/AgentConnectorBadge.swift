import DahliaFoundation
import SwiftUI

struct AgentConnectorBadge: View {
    let connector: AgentDefinition.Connector
    var connectionStatus: String?
    @State private var isPresented = false
    @State private var isHovered = false

    var body: some View {
        Button { isPresented = true } label: {
            HStack(spacing: 6) {
                Label(connector.name, systemImage: symbol)
                Text(connector.required ? L10n.agentPackageRequired : L10n.agentPackageOptional)
                    .foregroundStyle(.secondary)
            }
            .font(.dahliaSecondary.weight(.medium))
            .dahliaChipSurface(isHovered: isHovered || isPresented, tint: .orange.mix(with: .yellow, by: 0.25))
            .overlay {
                Capsule().strokeBorder(.orange.opacity(isHovered || isPresented ? 0.8 : 0.4), lineWidth: 1)
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(L10n.agentPackageConnectorDetails)
        .accessibilityLabel(connector.name)
        .accessibilityValue(connector.required ? L10n.agentPackageRequired : L10n.agentPackageOptional)
        .accessibilityHint(L10n.agentPackageConnectorDetails)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            AgentConnectorExplanation(connector: connector, connectionStatus: connectionStatus)
        }
    }

    private var symbol: String {
        switch connector.kind {
        case .meetings: "waveform"
        case .calendar: "calendar"
        case .mcp: "puzzlepiece.extension"
        case .webSearch: "globe"
        }
    }
}
