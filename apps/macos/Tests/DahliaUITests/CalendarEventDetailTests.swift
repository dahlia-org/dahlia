@testable import DahliaAI
@testable import DahliaDomain
#if canImport(Testing)
    import DahliaFoundation
    import Foundation
    import Testing
    @testable import DahliaUI

    @MainActor
    struct CalendarEventDetailTests {
        @Test(arguments: [0.0, 86400.0], [false, true])
        func duplicateEventIDsStayWithinTheListedCalendar(spacing: TimeInterval, includeCalendar: Bool) async throws {
            let first = event(calendar: "first", start: .init(timeIntervalSince1970: 1_900_000_000), title: "Wrong calendar")
            let target = event(calendar: "second", start: first.startDate.addingTimeInterval(spacing), title: "Target")
            let snapshot = AgentCalendarSnapshot(events: [first, target], successfulProviders: ["google-test"])
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, calendarSnapshot: { snapshot })
            var args: [String: JSONValue] = [
                "provider": .string("google-test"), "event_id": .string("shared"),
                "start": .string(target.startDate.ISO8601Format()),
            ]
            if includeCalendar { args["calendar_id"] = .string(target.calendarID) }
            if !includeCalendar, spacing == 0 {
                await #expect(throws: AgentInboxService.Failure.self) { try await chat.calendarTool("calendar_event_get", args: args) }
            } else {
                let result = try await chat.calendarTool("calendar_event_get", args: args)
                #expect(result.objectValue?["event"]?.objectValue?["title"] == .string("Target"))
                #expect(result.objectValue?["event"]?.objectValue?["calendar_id"] == .string("second"))
            }
            args["calendar_id"] = .string("unselected")
            await #expect(throws: AgentInboxService.Failure.self) { try await chat.calendarTool("calendar_event_get", args: args) }
        }

        @Test func listedStartDisambiguatesOccurrencesWithinOneCalendar() async throws {
            let first = event(calendar: "home", start: .init(timeIntervalSince1970: 1_900_000_000), title: "Earlier occurrence")
            let target = event(calendar: "home", start: first.startDate.addingTimeInterval(86400), title: "Target occurrence")
            let snapshot = AgentCalendarSnapshot(events: [first, target], successfulProviders: ["google-test"])
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, calendarSnapshot: { snapshot })
            var args: [String: JSONValue] = ["provider": .string("google-test"), "event_id": .string("shared"), "calendar_id": .string("home")]
            await #expect(throws: AgentInboxService.Failure.self) { try await chat.calendarTool("calendar_event_get", args: args) }
            args["start"] = .string(target.startDate.ISO8601Format())
            let result = try await chat.calendarTool("calendar_event_get", args: args)
            #expect(result.objectValue?["event"]?.objectValue?["title"] == .string("Target occurrence"))
        }

        private func event(calendar: String, start: Date, title: String) -> CalendarEvent {
            CalendarEvent(
                id: "\(calendar)-\(start)", calendarID: calendar, calendarName: calendar, calendarColorHex: nil,
                platform: "google-test", platformId: "shared", title: title, description: "", icalUid: nil,
                startDate: start, endDate: start.addingTimeInterval(3600), isAllDay: false, conferenceURI: nil
            )
        }
    }
#endif
