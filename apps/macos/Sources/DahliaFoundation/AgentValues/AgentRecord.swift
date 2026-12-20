import Foundation

/// One of the user's agents: who it is, where its home is, and its current thread. `agent.json` in its home is a copy
/// Dahlia writes from this row.
package struct AgentRecord: Codable, Identifiable, Sendable, Equatable {
    package var id: String
    package var name: String
    /// The home's folder name under `agents/`, fixed when the agent is made so a rename never moves its files.
    package var directory: String
    /// `mascot:<id>`, one of the bundled pictures.
    package var avatar: String
    /// The avatar's tile color, `#rrggbb`.
    package var color: String
    /// The thread the user talks with it in; nil until it is first needed.
    package var threadID: String?
    package var settings = AgentSettings()
    package var createdAt: Date
    package var updatedAt: Date

    package enum CodingKeys: String, CodingKey {
        case id, name, directory, avatar, color, threadID, createdAt, updatedAt
        case settings = "settingsJSON"
    }

    package init(
        id: String,
        name: String,
        directory: String,
        avatar: String,
        color: String,
        threadID: String? = nil,
        settings: AgentSettings = AgentSettings(),
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.name = name
        self.directory = directory
        self.avatar = avatar
        self.color = color
        self.threadID = threadID
        self.settings = settings
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    package var portableDefinition: AgentDefinition {
        var definition = settings.definition ?? AgentDefinition(
            id: "agent-" + id.lowercased(), name: name, avatar: avatar, color: color
        )
        definition.identity.name = name
        definition.identity.avatar = avatar
        definition.identity.color = color
        definition.tools.workers.denied = settings.workerDeniedTools
        return definition
    }

}
