import DahliaFoundation
import Foundation
import Observation
@testable import DahliaAI
@testable import DahliaCalendar
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct AgentCalendarProviderReadTests {
        @Test func eventDetailsExcludeProvidersThatDidNotLoad() async throws {
            let snapshot = AgentCalendarSnapshot(events: [Self.event(apple: false).scoped(to: "failed")])
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, calendarSnapshot: { snapshot })
            await #expect(throws: AgentInboxService.Failure.self) {
                try await chat.calendarTool("calendar_event_get", args: [
                    "provider": .string("failed"), "event_id": .string("same"),
                ], now: Self.now)
            }
        }

        @Test(arguments: [false, true], ["connected", "signedOut", "disabled"])
        func allReadToolsIncludeAvailableGoogleAlongsideApple(throughDatabricks: Bool, googleState: String) async throws {
            let suite = "AgentCalendarProviderReadTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let connection = CalendarProviderConnection(
                provider: throughDatabricks ? .databricks(connectionID: .v7()) : .google(connectionID: .v7()),
                service: .googleCalendar, displayName: "Google"
            )
            defaults.set(googleState == "disabled" ? [] : [connection.id], forKey: CalendarProviderCollection.enabledConnectionsKey)
            let preferences = PreferencesStore(defaults: defaults)
            let google = GoogleStore(authorized: googleState != "signedOut")
            let providers = CalendarProviderCollection(
                preferences: preferences, observesChanges: false, loadConnections: { [connection] }, makeStore: { _ in google }
            )
            await providers.activateAfterAccountMigration()
            defer { providers.stop() }
            let mac = MacCalendarStore(
                eventStoreProvider: AppleStore(), preferences: preferences, now: { Self.now }, storeChangedNotification: nil
            )
            await mac.refreshIfNeeded()
            defer { mac.stop() }
            let chat = ChatSessionEngine(runtime: TestPiRuntime { _ in TestPiTransport() }.service, calendarSnapshot: {
                await AgentCalendarSnapshot.current(enabledSources: [.macOS, .google], providers: providers, macCalendar: mac)
            })
            let includesGoogle = googleState == "connected"
            let appleID = CalendarEventPlatform.macOSCalendar
            let expectedProviders: Set<String> = includesGoogle ? [appleID, connection.id] : [appleID]
            let list = try await chat.calendarTool("calendar_event_list", args: [:], now: Self.now)
            let events = try #require(list.objectValue?["events"]?.arrayValue)
            #expect(Set(events.compactMap { $0.objectValue?["provider"]?.stringValue }) == expectedProviders)
            // Both providers deliberately use the same event and calendar IDs.
            for provider in expectedProviders {
                for includeStart in [false, true] {
                    var args: [String: JSONValue] = [
                        "provider": .string(provider), "event_id": .string("same"), "calendar_id": .string("primary"),
                    ]
                    if includeStart { args["start"] = .string(Self.event(apple: provider == appleID).startDate.ISO8601Format()) }
                    let detail = try await chat.calendarTool("calendar_event_get", args: args, now: Self.now)
                    #expect(detail.objectValue?["event"]?.objectValue?["provider"] == .string(provider))
                    #expect(detail.objectValue?["event"]?.objectValue?["location"] == .string(provider == appleID ? "Apple" : "Google"))
                }
            }
            let busy = try await chat.calendarTool("calendar_freebusy_query", args: [:], now: Self.now)
            #expect(Set(busy.objectValue?["loaded_providers"]?.arrayValue?.compactMap(\.stringValue) ?? []) == expectedProviders)
            #expect(busy.objectValue?["busy"]?.arrayValue?.count == (includesGoogle ? 2 : 1))
            // Google has no display snapshot: even get without start must read it live.
            #expect((google.readCount > 0) == (googleState != "disabled"))
            for tool in ["calendar_event_update", "calendar_event_delete", "calendar_event_respond"] {
                await #expect(throws: AgentInboxService.Failure.self) {
                    try await chat.calendarTool(tool, args: [
                        "provider": .string(connection.id), "event_id": .string("same"), "response": .string("accepted"),
                    ], now: Self.now)
                }
            }
        }

        private static let now = Date(timeIntervalSince1970: 1_900_000_000)

        private static func event(apple: Bool) -> CalendarEvent {
            let start = now.addingTimeInterval(apple ? 3600 : 10800)
            return CalendarEvent(
                id: "same", calendarID: "primary", calendarName: "Primary", calendarColorHex: nil,
                platform: apple ? CalendarEventPlatform.macOSCalendar : CalendarEventPlatform.googleCalendar,
                platformId: "same", title: apple ? "Apple" : "Google", description: "Details", icalUid: nil,
                startDate: start, endDate: start.addingTimeInterval(3600), isAllDay: false,
                location: apple ? "Apple" : "Google", conferenceURI: nil
            )
        }

        @MainActor @Observable
        final class GoogleStore: CalendarConnectionStore {
            let source: CalendarSource = .google
            var upcomingEvents: [CalendarEvent] { [] }
            var state: CalendarConnectionState { authorized ? .failed : .signedOut }
            var isLoaded: Bool { false }
            var hasFetchedEvents: Bool { false }
            var lastErrorMessage: String? { nil }
            var readRevision: UInt64 { 0 }
            var readCount = 0
            let authorized: Bool

            init(authorized: Bool) { self.authorized = authorized }
            func setActive(_: Bool) {}
            func refreshIfNeeded(force _: Bool) async {}
            func events(from _: Date, to _: Date) throws -> [CalendarEvent] {
                readCount += 1
                guard authorized else { throw CancellationError() }
                return [AgentCalendarProviderReadTests.event(apple: false)]
            }
        }

        private struct AppleStore: MacCalendarEventStoreProviding {
            var initialAuthorizationStatus: MacCalendarAuthorizationStatus { .fullAccess }
            func authorizationStatus() async -> MacCalendarAuthorizationStatus { .fullAccess }
            func requestFullAccessToEvents() async throws -> Bool { true }
            func fetchCalendarList() async throws -> [CalendarListItem] {
                [.init(id: "primary", title: "Apple", colorHex: nil, isPrimary: true, isWritable: true)]
            }

            func fetchUpcomingEvents(calendars _: [CalendarListItem], now _: Date, until _: Date) async throws -> [CalendarEvent] {
                await [AgentCalendarProviderReadTests.event(apple: true)]
            }
        }
    }
#endif
