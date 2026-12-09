import DahliaAI
import DahliaDomain
import DahliaFoundation
import SwiftUI

/// The Help modal: illustrated explanations of how Dahlia works, one topic per sidebar item.
package struct HelpModalView: View {
    package enum Topic: CaseIterable, Hashable {
        case summary
        case providers
        case agents
        case modes
        case dahliaMCP

        package var title: String {
            switch self {
            case .summary: L10n.howItWorksSummaryTopic
            case .providers: L10n.howItWorksProvidersTopic
            case .agents: L10n.howItWorksAgentsTopic
            case .modes: L10n.howItWorksModesTopic
            case .dahliaMCP: L10n.dahliaMCP
            }
        }

        package var systemImage: String {
            switch self {
            case .summary: "doc.text"
            case .providers: "person.crop.circle"
            case .agents: "person.2"
            case .modes: "tablecells"
            case .dahliaMCP: "point.3.connected.trianglepath.dotted"
            }
        }
    }

    package let onClose: () -> Void
    package let onOpenSettings: (SettingsCategory) -> Void

    @State private var topic = Topic.summary

    package var body: some View {
        GeometryReader { geometry in
            ZStack {
                DahliaModalBackdrop(action: onClose)

                card
                    .frame(
                        width: min(980, geometry.size.width - 48),
                        height: min(760, geometry.size.height - 48)
                    )
                    .dahliaModalSurface()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .dahliaAppearance()
    }

    private var card: some View {
        VStack(spacing: 0) {
            DahliaWindowHeader(allowsWindowDragging: false) {
                Text(L10n.help)
                    .font(.dahliaHeadline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 12)
                DahliaWindowHeaderIconButton(label: L10n.close, systemImage: "xmark", action: onClose)
                    .keyboardShortcut(.cancelAction)
            }

            Divider()

            HStack(spacing: 0) {
                List(selection: $topic) {
                    ForEach(Topic.allCases, id: \.self) { topic in
                        MainSidebarNavigationLabel(
                            title: topic.title,
                            systemImage: topic.systemImage,
                            isSelected: self.topic == topic
                        )
                        .tag(topic)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .frame(width: 220)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        switch topic {
                        case .summary: SummaryExplainer()
                        case .providers: ProvidersExplainer()
                        case .agents: AgentsExplainer()
                        case .modes: ModesExplainer()
                        case .dahliaMCP: DahliaMCPExplainer(onOpenSettings: openDahliaMCPSettings)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                }
                .id(topic)
            }
        }
    }

    private func openDahliaMCPSettings() {
        onClose()
        onOpenSettings(.dahliaMCP)
    }
}
