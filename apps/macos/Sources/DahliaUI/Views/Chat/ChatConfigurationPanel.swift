import DahliaFoundation
import SwiftUI

package struct ChatConfigurationPanel: View {
    @Bindable var session: ChatSessionModel
    @Binding var showsModels: Bool

    package var body: some View {
        HStack(spacing: 0) {
            if showsModels {
                // Choosing a model or level keeps the panel open; a click outside or Escape closes it.
                ChatModelPickerPanel(session: session, height: panelHeight)

                Divider()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: ChatDesign.configurationRowSpacing) {
                    Text(L10n.responsePerformance)
                        .font(.dahliaBody)
                        .foregroundStyle(DahliaDesign.optionalTextColor)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 2)

                    ForEach(effortLevels) { effort in
                        ChatConfigurationRow(
                            title: effort.displayName,
                            isSelected: effort.reasoningEffort == session.selectedEffort,
                            isEnabled: supportedEfforts.contains(effort.reasoningEffort),
                            action: { session.selectEffort(effort.reasoningEffort) }
                        )
                    }

                    Divider()
                        .padding(.vertical, 4)

                    ChatConfigurationRow(
                        title: selectedModelName,
                        isSelected: false,
                        trailingSystemImage: "chevron.right",
                        action: toggleModels
                    )
                }
                .padding(10)
            }
            .scrollIndicators(.hidden)
            .frame(
                width: ChatDesign.configurationPanelWidth,
                height: panelHeight,
                alignment: .topLeading
            )
        }
        .frame(height: panelHeight)
        .chatPanelStyle()
    }

    private var supportedEfforts: Set<String> {
        Set(session.effortOptions.map(\.reasoningEffort))
    }

    /// Pi's levels, then any other level the model offers.
    private var effortLevels: [ReasoningEffortOption] {
        ChatDesign.reasoningEfforts.map { ReasoningEffortOption(reasoningEffort: $0, description: "") }
            + session.effortOptions.filter { !ChatDesign.reasoningEfforts.contains($0.reasoningEffort) }
    }

    private var panelHeight: CGFloat {
        ChatDesign.configurationPanelHeight(effortCount: effortLevels.count)
    }

    private var selectedModelName: String {
        session.models.first(where: { $0.model == session.selectedModelID })?.displayName
            ?? session.selectedModelID
    }

    private func toggleModels() {
        showsModels.toggle()
    }
}
