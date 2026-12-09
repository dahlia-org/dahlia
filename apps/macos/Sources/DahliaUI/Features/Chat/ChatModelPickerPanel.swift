import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// The chat's models, grouped under their providers in the order Pi lists them.
package struct ChatModelPickerPanel: View {
    @Bindable var session: ChatSessionController
    package let height: CGFloat

    package var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: ChatDesign.configurationRowSpacing) {
                Text(L10n.model)
                    .font(.dahliaBody)
                    .foregroundStyle(DahliaDesign.optionalTextColor)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 2)

                ForEach(groups, id: \.providerID) { group in
                    Text(title(of: group.providerID))
                        .font(.dahliaSecondary)
                        .foregroundStyle(DahliaDesign.optionalTextColor)
                        .lineLimit(1)
                        // The workspace name leads the host, so the cloud domain is what gets cut.
                        .truncationMode(.tail)
                        .padding(.horizontal, 10)
                        .padding(.top, 4)

                    ForEach(group.models) { model in
                        ChatConfigurationRow(
                            title: name(of: model, in: group.providerID),
                            isSelected: model.model == session.composer.selectedModelID,
                            action: { session.selectModel(model.model) }
                        )
                    }
                }
            }
            .padding(10)
        }
        .scrollIndicators(.hidden)
        .frame(
            width: ChatDesign.modelPanelWidth,
            height: height
        )
    }

    private var groups: [(providerID: String, models: [AIModel])] {
        let sorted = session.composer.models.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        let providerIDs = session.composer.models.map(providerID).reduce(into: [String]()) { ids, id in
            if !ids.contains(id) { ids.append(id) }
        }
        return providerIDs.map { id in (id, sorted.filter { providerID(of: $0) == id }) }
    }

    private func providerID(of model: AIModel) -> String {
        String(model.model.prefix { $0 != "/" })
    }

    private func title(of providerID: String) -> String {
        if let subscription = PiSubscription(rawValue: providerID) { return subscription.displayName }
        let name = session.workspaceSettings.databricksConnections
            .first { URL(string: $0.host).map(AgentMCPProvider.id(for:)) == providerID }?.name
        return name ?? L10n.unityGatewayHost(providerID)
    }

    /// The group already names the workspace, which a workspace's model names carry for flat lists.
    private func name(of model: AIModel, in providerID: String) -> String {
        guard PiProviderConfiguration.isAddedWorkspace(providerID), let label = providerID.split(separator: ".").first else {
            return model.displayName
        }
        let suffix = " (\(label))"
        return model.displayName.hasSuffix(suffix) ? String(model.displayName.dropLast(suffix.count)) : model.displayName
    }
}
