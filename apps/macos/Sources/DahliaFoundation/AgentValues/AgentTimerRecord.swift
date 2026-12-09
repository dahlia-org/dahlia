import Foundation

/// A repeating schedule an agent keeps for the user: at each time it adds one event with `note` to the agent's inbox.
package struct AgentTimerRecord: Codable, Identifiable, Sendable, Equatable {
    package var id: String
    package var agentID: String
    package var name: String
    package var schedule: String
    package var note: String
    package var enabled: Bool
    /// When it last added an event, or was created, resumed, or rescheduled: no time before it is added later.
    package var lastFiredAt: Date
    /// The Gregorian local date (`yyyy-MM-dd`) of the weekday-and-time occurrence it last added, so moving time zones never adds
    /// the same day twice. Nil for intervals, and after a change that starts the schedule again.
    package var lastFireDate: String?
    package var createdAt: Date
    package var updatedAt: Date

    package init(
        id: String,
        agentID: String,
        name: String,
        schedule: String,
        note: String,
        enabled: Bool,
        lastFiredAt: Date,
        lastFireDate: String? = nil,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.agentID = agentID
        self.name = name
        self.schedule = schedule
        self.note = note
        self.enabled = enabled
        self.lastFiredAt = lastFiredAt
        self.lastFireDate = lastFireDate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
