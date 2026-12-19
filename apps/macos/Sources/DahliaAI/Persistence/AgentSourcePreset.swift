import DahliaFoundation
import Foundation

/// Built-in sources need no connector credentials. Each new agent gets independent source rows.
package enum AgentSourcePreset: Equatable, Sendable {
    case configured(AgentSourceRecord)
    case beforeMeetings(hours: Int)
    case meetings(start: Bool, end: Bool, waitForTranscript: Bool = false)

    // Saved names stay the same in every language, like connector names.
    package static let calendarName = "Calendar"
    package static let meetingName = "Meeting"

    func source(for agent: AgentRecord) -> AgentSourceRecord {
        var source = AgentSourceRecord(
            id: UUID.v7().uuidString, agentID: agent.id, name: "", server: "", instructions: "",
            intervalMinutes: 15, allowedSenders: "[]", enabled: true, createdAt: agent.createdAt, updatedAt: agent.createdAt
        )
        switch self {
        case var .configured(configured):
            configured.agentID = agent.id
            configured.createdAt = agent.createdAt
            configured.updatedAt = agent.createdAt
            return configured
        case let .beforeMeetings(hours):
            source.kind = "calendar"
            source.name = Self.calendarName
            source.leadHours = Double(hours)
        case let .meetings(start, end, waitForTranscript):
            source.kind = "meeting"
            source.name = Self.meetingName
            source.sourceOptions = .init(meetingStarted: start, meetingEnded: end)
            if waitForTranscript { source.sourceOptions.waitForTranscript = true }
        }
        return source
    }
}
