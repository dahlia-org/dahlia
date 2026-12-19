import DahliaFoundation
import SwiftUI

struct AgentPackageConnectionsView: View {
    let connectors: [AgentDefinition.Connector]
    private var visibleConnectors: [AgentDefinition.Connector] { connectors.filter { $0.kind != .meetings } }

    var body: some View {
        if !visibleConnectors.isEmpty {
            HStack(alignment: .top, spacing: 12) {
                Text(L10n.agentPackageConnections)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.vertical, DahliaDesign.chipVerticalPadding)
                FlowLayout(spacing: DahliaDesign.chipSpacing, rowSpacing: DahliaDesign.chipRowSpacing, alignment: .trailing) {
                    ForEach(visibleConnectors) { connector in
                        AgentConnectorBadge(connector: connector)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
}
