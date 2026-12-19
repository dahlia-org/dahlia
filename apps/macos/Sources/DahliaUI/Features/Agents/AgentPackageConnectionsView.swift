import DahliaFoundation
import SwiftUI

struct AgentPackageConnectionsView: View {
    let connectors: [AgentDefinition.Connector]
    let connections: [String: String]
    let bindings: [String: String]
    var choose: ((String, String?) -> Void)?

    var body: some View {
        if !connectors.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.agentPackageConnections).font(.dahliaSectionHeader)
                FlowLayout(spacing: DahliaDesign.chipSpacing, rowSpacing: DahliaDesign.chipRowSpacing) {
                    ForEach(connectors) { connector in
                        AgentConnectorBadge(connector: connector, connectionStatus: status(for: connector))
                    }
                }
                if let choose {
                    ForEach(connectors.filter { $0.kind == .mcp }) { connector in
                        Picker(connector.name, selection: Binding(
                            get: { bindings[connector.id] ?? "" },
                            set: { choose(connector.id, $0.isEmpty ? nil : $0) }
                        )) {
                            Text(L10n.agentPackageUnbound).tag("")
                            ForEach(connections.keys.sorted(), id: \.self) { id in
                                Text(verbatim: connections[id] ?? id).tag(id)
                            }
                            if let id = bindings[connector.id], connections[id] == nil {
                                Text(L10n.agentAlwaysOnConnectionUnavailable).tag(id)
                            }
                        }
                        .font(.dahliaBody)
                    }
                }
                if connectors.contains(where: { $0.kind == .mcp }) {
                    Text(L10n.agentPackageConnectionHint).font(.dahliaSecondary).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func status(for connector: AgentDefinition.Connector) -> String? {
        guard connector.kind == .mcp else { return nil }
        guard let id = bindings[connector.id] else { return L10n.agentPackageUnbound }
        return connections[id] ?? L10n.agentAlwaysOnConnectionUnavailable
    }
}
