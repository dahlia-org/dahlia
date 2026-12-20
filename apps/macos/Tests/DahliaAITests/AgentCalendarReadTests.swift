import DahliaFoundation
import Foundation
@testable import DahliaAI
@testable import DahliaDomain

#if canImport(Testing)
    import Testing

    struct AgentCalendarReadTests {
        @Test func eventDetailsExcludeProvidersThatDidNotLoad() {
            let now = Date(timeIntervalSince1970: 1_900_000_000)
            let event = CalendarEvent(
                id: "same", calendarID: "primary", calendarName: "Primary", calendarColorHex: nil,
                platformId: "same", title: "Google", description: "Details", icalUid: nil,
                startDate: now, endDate: now.addingTimeInterval(3600), isAllDay: false, conferenceURI: nil
            ).scoped(to: "failed")
            let snapshot = AgentCalendarSnapshot(events: [event])
            #expect(throws: AgentInboxService.Failure.self) {
                try ChatSessionEngine.readCalendarTool("calendar_event_get", args: [
                    "provider": .string("failed"), "event_id": .string("same"),
                ], snapshot: snapshot, now: now)
            }
        }
    }
#endif
