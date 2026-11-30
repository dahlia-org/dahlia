import Foundation
import GRDB

/// One of the user's agents: who it is, where its home is, and its current thread. `agent.json` in its home is a copy
/// Dahlia writes from this row.
struct AgentRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    static let databaseTableName = "agents"
    var id: String
    var name: String
    /// The home's folder name under `agents/`, fixed when the agent is made so a rename never moves its files.
    var directory: String
    /// `mascot:<id>`, one of the bundled pictures.
    var avatar: String
    /// The avatar's tile color, `#rrggbb`.
    var color: String
    /// The thread the user talks with it in; nil until it is first needed.
    var threadID: String?
    var settings = AgentSettings()
    var createdAt: Date
    var updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id, name, directory, avatar, color, threadID, createdAt, updatedAt
        case settings = "settingsJSON"
    }
}
