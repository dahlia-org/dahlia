import DahliaAI
import DahliaFoundation
import SwiftUI

package struct AgentViewWindowID: Hashable, Codable {
    let agentID: String
    let viewID: UUID
}

struct AgentViewWindow: View {
    @Environment(PiApplicationServices.self) private var pi
    let target: AgentViewWindowID?
    @State private var state = AgentViewWindowState()

    var body: some View {
        VStack(spacing: 0) {
            DahliaWindowHeader(reservesWindowControls: true) {
                if let agent = state.agent, let definition = state.definition {
                    Text(agent.name).lineLimit(1)
                    Text("/").foregroundStyle(.secondary)
                    Text(definition.name).lineLimit(1)
                }
                Spacer()
            }
            if let agent = state.agent, let definition = state.definition {
                AgentViewContent(agentID: agent.id, definition: definition, hasWorkspace: agent.settings.workspaceScope != nil)
                    .id(state.revision)
            } else if state.unavailable || target == nil {
                AgentViewPlaceholder()
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .font(.dahliaBody)
        .frame(minWidth: 360, minHeight: 280)
        .navigationTitle(state.definition?.name ?? AgentViewText.details)
        .task(id: target) {
            guard let target else { return }
            await state.observe(viewID: target.viewID) {
                let agent = try await pi.chat.agent(target.agentID)
                let views = try await pi.chat.agentViews(target.agentID)
                return (agent, views)
            }
        }
    }
}

@MainActor
@Observable
final class AgentViewWindowState {
    var agent: AgentRecord?
    var definition: AgentViewDefinition?
    var revision = UUID()
    var unavailable = false

    func observe(
        viewID: UUID,
        load: () async throws -> (AgentRecord, [AgentViewDefinition]),
        pause: () async throws -> Void = { try await Task.sleep(for: .seconds(3)) }
    ) async {
        while !Task.isCancelled {
            do {
                let (current, views) = try await load()
                guard !Task.isCancelled else { return }
                let view = views.first { $0.id == viewID }
                if current != agent { agent = current }
                if definition != view {
                    var previous = definition
                    if let view { previous?.name = view.name }
                    if previous != view { revision = UUID() }
                    definition = view
                }
                unavailable = view == nil
            } catch {
                guard !Task.isCancelled else { return }
                definition = nil
                unavailable = true
            }
            do { try await pause() } catch { return }
        }
    }
}
