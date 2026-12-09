import Foundation

/// The synchronized working copy is separate from this Mac's calendar references.
package struct MeetingCalendarSync: Codable, Equatable, Sendable {
    package struct Event: Codable, Equatable, Sendable {
        package var start: String
        package var end: String
        package var isAllDay: Bool
        package var attendees: [CalendarAttendeeSnapshot]?

        enum CodingKeys: String, CodingKey {
            case start, end
            case isAllDay = "is_all_day"
            case attendees
        }

        package init(_ event: CalendarEventRecord) {
            start = event.start.ISO8601Format()
            end = event.end.ISO8601Format()
            isAllDay = event.isAllDay
            attendees = event.attendees
        }
    }

    package var icalUid: String?
    package var recurrenceId: String?
    package var calendarEvent: Event?

    package init(icalUid: String?, recurrenceId: String?, calendarEvent: Event?) {
        self.icalUid = icalUid
        self.recurrenceId = recurrenceId
        self.calendarEvent = calendarEvent
    }

    package var payload: [String: Any] {
        [
            "icalUid": icalUid as Any? ?? NSNull(),
            "recurrenceId": recurrenceId as Any? ?? NSNull(),
            "calendarEvent": calendarEvent.map {
                var event: [String: Any] = [
                    "start": $0.start,
                    "end": $0.end,
                    "is_all_day": $0.isAllDay,
                ]
                if let attendees = $0.attendees {
                    event["attendees"] = attendees.map {
                        ["email": $0.email, "display_name": $0.displayName as Any? ?? NSNull()]
                    }
                }
                return event
            } as Any? ?? NSNull(),
        ]
    }
}
