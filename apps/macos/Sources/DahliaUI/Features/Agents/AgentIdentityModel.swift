import DahliaFoundation
import Foundation
import Observation

/// A single agent's inline identity draft and the result of saving it.
@MainActor
@Observable
package final class AgentIdentityModel {
    package private(set) var agent: AgentRecord
    package var name: String
    package var avatar: String
    package var color: String
    package private(set) var isSaving = false
    package private(set) var error: String?
    private var externalSaveGeneration = 0
    private let onSave: (String, String, String) async -> (agent: AgentRecord, error: String?)

    package init(agent: AgentRecord, onSave: @escaping (String, String, String) async -> (agent: AgentRecord, error: String?)) {
        self.agent = agent
        name = agent.name
        avatar = agent.avatar
        color = agent.color
        self.onSave = onSave
    }

    package func refresh(_ agent: AgentRecord, editingName: Bool, pickingAvatar: Bool) {
        if agent.name != self.agent.name || agent.avatar != self.agent.avatar || agent.color != self.agent.color {
            error = nil
        }
        self.agent = agent
        if !editingName { name = agent.name }
        if !pickingAvatar {
            avatar = agent.avatar
            color = agent.color
        }
    }

    /// A sidebar save supersedes prior feedback without replacing an active inline draft.
    package func didSaveExternally() {
        externalSaveGeneration += 1
        error = nil
    }

    package func save() {
        guard !isSaving else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            name = agent.name
            return
        }
        guard trimmed != agent.name || avatar != agent.avatar || color != agent.color else { return }
        isSaving = true
        Task { [avatar, color, externalSaveGeneration] in
            let result = await onSave(trimmed, avatar, color)
            if self.externalSaveGeneration == externalSaveGeneration {
                agent = result.agent
                name = result.agent.name
                self.avatar = result.agent.avatar
                self.color = result.agent.color
                error = result.error
            }
            isSaving = false
        }
    }
}
