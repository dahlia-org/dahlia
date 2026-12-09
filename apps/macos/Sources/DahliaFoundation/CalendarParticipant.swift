import Foundation

package enum CalendarParticipantKind: String, Codable, CaseIterable, Sendable {
    case person
    case room
    case resource
    case group
    case unknown
}

package struct CalendarParticipant: Codable, Equatable, Sendable {
    package let email: String?
    package let displayName: String?
    package let kind: CalendarParticipantKind
    package let isCurrentUser: Bool

    package func mergingMissingMetadata(from fallback: Self) -> Self {
        Self(
            email: email ?? fallback.email,
            displayName: CalendarAttendeeNormalizer.displayName(displayName)
                ?? CalendarAttendeeNormalizer.displayName(fallback.displayName),
            kind: kind == .unknown ? fallback.kind : kind,
            isCurrentUser: isCurrentUser || fallback.isCurrentUser
        )
    }

    package init(
        email: String? = nil,
        displayName: String? = nil,
        kind: CalendarParticipantKind,
        isCurrentUser: Bool
    ) {
        self.email = email
        self.displayName = displayName
        self.kind = kind
        self.isCurrentUser = isCurrentUser
    }
}

package struct CalendarAttendeeSnapshot: Codable, Equatable, Sendable {
    package let email: String
    package let displayName: String?

    package enum CodingKeys: String, CodingKey {
        case email
        case displayName = "display_name"
    }

    package init(
        email: String,
        displayName: String? = nil
    ) {
        self.email = email
        self.displayName = displayName
    }
}

package extension [CalendarParticipant] {
    var attendeeSnapshots: [CalendarAttendeeSnapshot] {
        var byEmail: [String: CalendarAttendeeSnapshot] = [:]
        for participant in self where participant.kind == .person && !participant.isCurrentUser {
            guard let rawEmail = participant.email,
                  let email = CalendarAttendeeNormalizer.email(rawEmail)
            else { continue }
            let displayName = CalendarAttendeeNormalizer.displayName(participant.displayName)
            if byEmail[email]?.displayName == nil || displayName != nil {
                byEmail[email] = CalendarAttendeeSnapshot(email: email, displayName: displayName)
            }
        }
        return byEmail.values.sorted { $0.email < $1.email }.prefix(1000).map(\.self)
    }
}
