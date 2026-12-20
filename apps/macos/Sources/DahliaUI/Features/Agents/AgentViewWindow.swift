import DahliaAI
import DahliaFoundation
import SwiftUI

package struct AgentViewWindowID: Hashable, Codable {
    let agentID: String
    var viewPath: String?
    var filePath: String?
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
                AgentViewContent(agent: agent, definition: definition)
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
            await state.observe(viewPath: target.viewPath, filePath: target.filePath) {
                try await pi.chat.agent(target.agentID)
            } loadViews: {
                try await pi.chat.agentViews(target.agentID)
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
        viewPath: String?,
        filePath: String? = nil,
        load: () async throws -> AgentRecord,
        loadViews: () async throws -> [AgentViewDefinition],
        pause: () async throws -> Void = { try await Task.sleep(for: .seconds(3)) }
    ) async {
        let linkedView = filePath.flatMap { path -> AgentViewDefinition? in
            guard AgentLink.validFilePath(path) else { return nil }
            return AgentViewDefinition(
                name: (path as NSString).lastPathComponent,
                path: path
            )
        }
        while !Task.isCancelled {
            do {
                let current = try await load()
                guard !Task.isCancelled else { return }
                let view = if filePath != nil { linkedView } else { try await loadViews().first { $0.path == viewPath } }
                guard !Task.isCancelled else { return }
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
