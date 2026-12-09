import Foundation

package struct CalendarEventRecord: Codable, Equatable, Sendable {
    package var icalUid: String
    package var recurrenceId: String
    package var createdAt: Date
    package var updatedAt: Date
    package var title: String
    package var description: String
    package var start: Date
    package var end: Date
    package var isAllDay: Bool
    package var conferenceURI: String?
    package var url: String?
    package var attendees: [CalendarAttendeeSnapshot] = []

    package enum CodingKeys: String, CodingKey {
        case icalUid = "ical_uid"
        case recurrenceId = "recurrence_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case title
        case description
        case start
        case end
        case isAllDay = "is_all_day"
        case conferenceURI = "conference_uri"
        case url
        case attendees = "attendees_json"
    }

    package init(
        icalUid: String,
        recurrenceId: String,
        createdAt: Date,
        updatedAt: Date,
        title: String,
        description: String,
        start: Date,
        end: Date,
        isAllDay: Bool,
        conferenceURI: String? = nil,
        url: String? = nil,
        attendees: [CalendarAttendeeSnapshot] = []
    ) {
        self.icalUid = icalUid
        self.recurrenceId = recurrenceId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.title = title
        self.description = description
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.conferenceURI = conferenceURI
        self.url = url
        self.attendees = attendees
    }
}
