import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct ChatMCPServersView: View {
    @Environment(\.resourceLocator) private var resources
    package let settings: AgentMCPSettings
    package let onOpenSettings: () -> Void

    package var body: some View {
        let servers = settings.servers.filter { $0.direct?.isEnabled != false }
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.agentMCPs)
                .font(.dahliaBody)
                .foregroundStyle(DahliaDesign.secondaryTextColor)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: ChatDesign.configurationRowHeight)
                .padding(.horizontal, 10)

            if servers.isEmpty {
                Text(L10n.chatNoMCPServers)
                    .font(.dahliaBody)
                    .foregroundStyle(DahliaDesign.secondaryTextColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(servers) { server in
                            HStack(spacing: 8) {
                                AgentMCPServiceLogo.image(for: server.service, resources: resources)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 16, height: 16)
                                    .accessibilityHidden(true)
                                Text(AgentMCPServer.displayName(for: server.service))
                                    .font(.dahliaBody)
                                    .foregroundStyle(DahliaDesign.primaryTextColor)
                            }
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: ChatDesign.configurationRowHeight, alignment: .leading)
                            .padding(.horizontal, 10)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .frame(idealHeight: min(CGFloat(servers.count) * ChatDesign.configurationRowHeight, 220), maxHeight: 220)
                .scrollBounceBehavior(.basedOnSize)
            }

            ChatConfigurationRow(
                title: L10n.chatConnectorSettings,
                isSelected: false,
                leadingSystemImage: "gearshape",
                action: onOpenSettings
            )
        }
        .padding(10)
    }

}
