import DahliaDomain
import DahliaFoundation
import SwiftUI

package struct AgentBreadcrumbList: View {
    @Environment(\.resourceLocator) private var resources
    @Environment(MainWindowNavigation.self) private var navigation
    @Environment(PiApplicationServices.self) private var pi
    @Environment(BreadcrumbHoverSession.self) private var hoverSession
    @State private var agents: [AgentRecord] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var request = 0

    package var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(agents) { agent in
                MainSidebarAccountMenuRow(
                    title: agent.name,
                    image: AgentAvatar.image(agent.avatar, resources: resources).map { Image(nsImage: $0) },
                    showsHelp: false
                ) {
                    hoverSession.dismissAll()
                    navigation.openAgent(agent)
                }
            }
            if isLoading {
                ProgressView().controlSize(.small)
            } else if let error {
                Button(L10n.retry) { request += 1 }.help(error)
            } else if agents.isEmpty {
                Text(L10n.agentEmptyTitle).font(.dahliaBody).foregroundStyle(.secondary)
            }
        }
        .task(id: request) {
            isLoading = true
            error = nil
            do {
                let summaries = try await pi.chat.orchestrator.agentSummaries()
                try Task.checkCancellation()
                agents = summaries.map(\.agent)
                isLoading = false
            } catch is CancellationError {
                return
            } catch {
                self.error = error.localizedDescription
                isLoading = false
            }
        }
    }
}
