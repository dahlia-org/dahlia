import DahliaFoundation
import SwiftUI

struct AgentConnectorExplanation: View {
    let connector: AgentDefinition.Connector
    var connectionStatus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(verbatim: connector.name).font(.dahliaHeadline)
                Text(connector.required ? L10n.agentPackageRequired : L10n.agentPackageOptional)
                    .foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(connector.purpose.localized)
                    if let connectionStatus {
                        LabeledContent(L10n.agentPackageConnectionSelection, value: connectionStatus)
                    }
                    Text(setupHint).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .frame(height: 180)
        }
        .font(.dahliaBody)
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }

    private var setupHint: String {
        switch connector.kind {
        case .mcp: L10n.agentPackageConnectionHint
        case .webSearch: L10n.agentPackageWebHint
        case .calendar, .meetings: L10n.agentPackageBuiltin
        }
    }
}
