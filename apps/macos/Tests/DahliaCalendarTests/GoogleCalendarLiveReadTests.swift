import DahliaFoundation
import DahliaProviderAccounts
import Foundation
@testable import DahliaCalendar
@testable import DahliaDomain
#if canImport(Testing)
    import Testing

    @MainActor
    struct GoogleCalendarLiveReadTests {
        @Test func liveReadRecoversFromProjectionFailureAndKeepsExactRange() async throws {
            let defaults = liveReadDefaults()
            defaults.set("[\"primary\"]", forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).unassigned")
            let api = MockGoogleCalendarAPIClient(calendars: [primaryCalendar], eventsResult: .failure(CalendarRefreshTestError.requestFailed))
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: api,
                preferences: PreferencesStore(defaults: defaults),
                now: { fixtureNow }
            )
            await store.restoreSessionIfNeeded()
            #expect(store.state == .failed && !store.hasFetchedEvents)
            api.eventsResult = .success([fixtureEvent])
            let from = try Date("2027-03-01T12:00:00-08:00", strategy: .iso8601)
            let to = from.addingTimeInterval(14 * 86400)
            #expect(try await store.events(from: from, to: to) == [fixtureEvent])
            #expect(api.requestedEnd == to)
            #expect(store.state == .failed && store.upcomingEvents.isEmpty)
        }

        @Test(arguments: [false, true])
        func liveReadDoesNotReportUnresolvedSelectedCalendarsAsEmpty(savedSelection: Bool) async throws {
            let defaults = liveReadDefaults()
            defaults.set(savedSelection ? "[\"primary\"]" : "[]", forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).unassigned")
            let api = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent], suspendsCalendarList: true)
            api.returnsAllEventsImmediately = true
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: api,
                preferences: PreferencesStore(defaults: defaults),
                now: { fixtureNow }
            )
            let restore = Task { await store.restoreSessionIfNeeded() }
            try #require(await pollUntil { api.fetchCalendarListCallCount == 1 })
            #expect(store.isAuthorized && store.availableCalendars.isEmpty)
            await #expect(throws: CalendarAccessError.self) {
                try await store.events(from: fixtureNow, to: fixtureNow.addingTimeInterval(14 * 86400))
            }
            #expect(api.fetchEventsCallCount == 0)
            api.finishCalendarListFetch()
            await restore.value
            #expect(try await store.events(from: fixtureNow, to: fixtureNow.addingTimeInterval(14 * 86400)) == (savedSelection ? [fixtureEvent] : []))
        }

        @Test func liveReadSurvivesARoutineProjectionRefresh() async throws {
            let defaults = liveReadDefaults()
            defaults.set("[\"primary\"]", forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).unassigned")
            let api = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: api,
                preferences: PreferencesStore(defaults: defaults),
                now: { fixtureNow }
            )
            await store.restoreSessionIfNeeded()
            let revision = store.readRevision
            let read = Task { try await store.events(from: fixtureNow, to: fixtureNow.addingTimeInterval(14 * 86400)) }
            try #require(await pollUntil { api.fetchEventsCallCount == 2 })
            api.returnsAllEventsImmediately = true
            await store.refreshIfNeeded(force: true)
            #expect(store.readRevision == revision)
            api.resumePendingRequest(at: 0, with: [fixtureEvent])
            #expect(try await read.value == [fixtureEvent])
        }

        @Test(arguments: ["selection", "disable", "disconnect"])
        func liveReadDiscardsResultsAfterScopeChanges(change: String) async throws {
            let defaults = liveReadDefaults()
            defaults.set("[\"primary\"]", forKey: "\(GoogleCalendarStore.accountSelectedCalendarIDsKey).unassigned")
            let api = ControllableGoogleCalendarAPIClient(initialEvents: [fixtureEvent])
            let store = GoogleCalendarStore(
                directory: TestProviderAccounts.directory,
                signInProvider: MockGoogleCalendarSignInProvider(hasPreviousSignIn: true),
                apiClient: api,
                preferences: PreferencesStore(defaults: defaults),
                now: { fixtureNow }
            )
            await store.restoreSessionIfNeeded()
            let read = Task { try await store.events(from: fixtureNow, to: fixtureNow.addingTimeInterval(14 * 86400)) }
            try #require(await pollUntil { api.fetchEventsCallCount == 2 })
            switch change {
            case "selection": store.setCalendarSelection([])
            case "disable": store.setActive(false)
            default: await store.disconnect()
            }
            api.resumePendingRequest(at: 0, with: [fixtureEvent])
            await #expect(throws: CancellationError.self) { try await read.value }
        }

    }

    private let fixtureNow = Date(timeIntervalSince1970: 1_776_384_000)
    private let primaryCalendar = CalendarListItem(id: "primary", title: "Primary", colorHex: nil, isPrimary: true)
    private let fixtureEvent = CalendarEvent(
        id: "live", calendarID: "primary", calendarName: "Primary", calendarColorHex: nil, platformId: "live",
        title: "Live", description: "", icalUid: nil, startDate: fixtureNow, endDate: fixtureNow.addingTimeInterval(3600),
        isAllDay: false, conferenceURI: nil
    )

    private func liveReadDefaults() -> UserDefaults {
        UserDefaults(suiteName: "GoogleCalendarLiveReadTests.\(UUID())")!
    }
#endif
