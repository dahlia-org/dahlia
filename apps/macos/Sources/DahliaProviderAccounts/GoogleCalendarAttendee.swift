import DahliaDomain
import DahliaFoundation
import Foundation

package struct GoogleCalendarAttendee: Decodable {
    package let email: String?
    package let displayName: String?
    package let isCurrentUser: Bool
    package let isOrganizer: Bool
    package let isOptional: Bool
    package let isResource: Bool
    package let responseStatus: String?

    private enum CodingKeys: String, CodingKey {
        case email
        case displayName
        case isCurrentUser = "self"
        case isOrganizer = "organizer"
        case isOptional = "optional"
        case isResource = "resource"
        case responseStatus
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        email = try container.decodeIfPresent(String.self, forKey: .email)
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        isCurrentUser = try container.decodeIfPresent(Bool.self, forKey: .isCurrentUser) ?? false
        isOrganizer = try container.decodeIfPresent(Bool.self, forKey: .isOrganizer) ?? false
        isOptional = try container.decodeIfPresent(Bool.self, forKey: .isOptional) ?? false
        isResource = try container.decodeIfPresent(Bool.self, forKey: .isResource) ?? false
        responseStatus = try container.decodeIfPresent(String.self, forKey: .responseStatus)
    }

    package func calendarParticipant() -> CalendarParticipant {
        CalendarParticipant(
            email: email,
            displayName: displayName,
            kind: isResource ? .resource : .person,
            isCurrentUser: isCurrentUser
        )
    }
}
