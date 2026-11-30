import Foundation
import GRDB

/// A repeating schedule an agent keeps for the user: at each time it adds one event with `note` to the agent's inbox.
struct AgentTimerRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Sendable, Equatable {
    static let databaseTableName = "agent_timers"
    var id: String
    var agentID: String
    var name: String
    var schedule: String
    var note: String
    var enabled: Bool
    /// When it last added an event, or was created, resumed, or rescheduled: no time before it is added later.
    var lastFiredAt: Date
    /// The Gregorian local date (`yyyy-MM-dd`) of the weekday-and-time occurrence it last added, so moving time zones never adds
    /// the same day twice. Nil for intervals, and after a change that starts the schedule again.
    var lastFireDate: String?
    var createdAt: Date
    var updatedAt: Date
}
