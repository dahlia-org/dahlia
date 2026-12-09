package struct CalendarEventFilter: Equatable, Sendable {
    package let includesAllDayEvents: Bool
    package let includesEventsWithoutOtherAttendees: Bool
    package let includesEventsWithoutConferenceURI: Bool
    package let includesUnconfirmedEvents: Bool
    package let includesDeclinedEvents: Bool
    package let includesOutOfOfficeEvents: Bool

    package init(
        includesAllDayEvents: Bool = false,
        includesEventsWithoutOtherAttendees: Bool = true,
        includesEventsWithoutConferenceURI: Bool = true,
        includesUnconfirmedEvents: Bool = false,
        includesDeclinedEvents: Bool = false,
        includesOutOfOfficeEvents: Bool = false
    ) {
        self.includesAllDayEvents = includesAllDayEvents
        self.includesEventsWithoutOtherAttendees = includesEventsWithoutOtherAttendees
        self.includesEventsWithoutConferenceURI = includesEventsWithoutConferenceURI
        self.includesUnconfirmedEvents = includesUnconfirmedEvents
        self.includesDeclinedEvents = includesDeclinedEvents
        self.includesOutOfOfficeEvents = includesOutOfOfficeEvents
    }

    package func includes(_ event: CalendarEvent) -> Bool {
        if !includesAllDayEvents, event.isAllDay {
            return false
        }
        if !includesEventsWithoutOtherAttendees, !event.hasOtherAttendees {
            return false
        }
        if !includesEventsWithoutConferenceURI, event.conferenceURI == nil {
            return false
        }
        if !includesUnconfirmedEvents, !event.isAttending, !event.isDeclined {
            return false
        }
        if !includesDeclinedEvents, event.isDeclined {
            return false
        }
        if !includesOutOfOfficeEvents, event.isOutOfOffice {
            return false
        }
        return true
    }
}
