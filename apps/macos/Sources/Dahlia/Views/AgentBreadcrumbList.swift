import SwiftUI

struct AgentBreadcrumbList: View {
    @Environment(BreadcrumbHoverSession.self) private var hoverSession
    @State private var agents: [AgentRecord] = []
    @State private var isLoading = true
    @State private var error: String?
    @State private var request = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(agents) { agent in
                MainSidebarAccountMenuRow(
                    title: agent.name,
                    image: AgentAvatar.image(agent.avatar).map { Image(nsImage: $0) },
                    showsHelp: false
                ) {
                    hoverSession.dismissAll()
                    NotificationCenter.default.post(name: AgentLearningSettings.openAgent, object: agent)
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
                let summaries = try await PiChatService.shared.agentSummaries()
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
