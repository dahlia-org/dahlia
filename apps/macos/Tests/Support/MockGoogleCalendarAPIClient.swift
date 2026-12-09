import DahliaFoundation
import DahliaProviderAccounts
import Foundation
@testable import DahliaCalendar

@MainActor
final class MockGoogleCalendarAPIClient: GoogleCalendarAPIClientProviding {
    private let calendarsResult: Result<[CalendarListItem], Error>
    var eventsResult: Result<[CalendarEvent], Error>
    private(set) var fetchEventsCallCount = 0
    private(set) var requestedEnd: Date?

    init(
        calendars: [CalendarListItem] = [],
        events: [CalendarEvent] = [],
        eventsResult: Result<[CalendarEvent], Error>? = nil
    ) {
        calendarsResult = .success(calendars)
        self.eventsResult = eventsResult ?? .success(events)
    }

    func fetchCalendarList(session _: GoogleSession) async throws -> [CalendarListItem] {
        try calendarsResult.get()
    }

    func fetchUpcomingEvents(
        session _: GoogleSession,
        calendars _: [CalendarListItem],
        now _: Date,
        until end: Date
    ) async throws -> [CalendarEvent] {
        fetchEventsCallCount += 1
        requestedEnd = end
        return try eventsResult.get()
    }
}
