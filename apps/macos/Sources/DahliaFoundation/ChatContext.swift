import Foundation

package enum ChatContext: Equatable, Sendable {
    case project(id: UUID, name: String, description: String)
    case meeting(
        id: UUID,
        name: String,
        calendarEvent: ChatCalendarEventContext?
    )
    case meetingDraft(
        id: UUID?,
        name: String,
        calendarEvent: ChatCalendarEventContext?
    )

    package var displayName: String {
        switch self {
        case let .project(_, name, _):
            name
        case let .meeting(_, name, _), let .meetingDraft(_, name, _):
            name
        }
    }

    package var meetingName: String { displayName }

    package var calendarEvent: ChatCalendarEventContext? {
        switch self {
        case .project:
            nil
        case let .meeting(_, _, calendarEvent), let .meetingDraft(_, _, calendarEvent):
            calendarEvent
        }
    }

    package var isDraft: Bool {
        if case .meetingDraft = self {
            true
        } else {
            false
        }
    }

    package func sharesConversationSection(with other: Self) -> Bool {
        switch (self, other) {
        case let (.project(id, _, _), .project(otherID, _, _)):
            return id == otherID
        case let (.meeting(id, _, _), .meeting(otherID, _, _)):
            return id == otherID
        case let (.meetingDraft(id?, _, _), .meetingDraft(otherID?, _, _)):
            return id == otherID
        case (.meetingDraft(nil, _, _), .meetingDraft(nil, _, _)):
            if let calendarIdentity,
               let otherIdentity = other.calendarIdentity {
                return calendarIdentity == otherIdentity
            }
            return self == other
        case (.meetingDraft, .meeting), (.meeting, .meetingDraft):
            guard let calendarIdentity,
                  let otherIdentity = other.calendarIdentity else { return false }
            return calendarIdentity == otherIdentity
        case (.project, _), (_, .project):
            return false
        default:
            return false
        }
    }

    private var calendarIdentity: String? {
        guard let calendarEvent,
              let icalUID = calendarEvent.icalUID?.nilIfBlank else { return nil }
        return "\(icalUID)\u{1F}\(calendarEvent.start.timeIntervalSinceReferenceDate)"
    }
}
