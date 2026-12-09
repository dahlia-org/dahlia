import Combine
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
import Observation
@testable import Dahlia
@testable import DahliaCalendar
@testable import DahliaDomain
@testable import DahliaUI

#if canImport(Testing)
    import Testing

    @MainActor
    struct CalendarSourceCoordinatorTests {
        @Test
        func refreshesOnlyEnabledSourcesAndAggregatesTheirEvents() async {
            let googleEvent = event(id: "google", platform: CalendarEventPlatform.googleCalendar, icalUid: "shared")
            let macEvent = event(id: "mac", platform: CalendarEventPlatform.macOSCalendar)
            let duplicateMacEvent = event(id: "mac-duplicate", platform: CalendarEventPlatform.macOSCalendar, icalUid: "shared")
            let googleStore = FakeCalendarEventSourceStore(source: .google, events: [googleEvent])
            let macStore = FakeCalendarEventSourceStore(source: .macOS, events: [duplicateMacEvent, macEvent])
            let coordinator = CalendarSourceCoordinator(stores: [googleStore, macStore])

            await coordinator.refreshEnabledSources([.google])

            #expect(googleStore.refreshCallCount == 1)
            #expect(macStore.refreshCallCount == 0)
            #expect(coordinator.events(for: [.google]) == [googleEvent])
            #expect(coordinator.events(for: [.google, .macOS]) == [googleEvent, macEvent])
        }

        @Test
        func visibleUpcomingEventsDropEventsThatEndedByTheGivenTimeAndKeepScheduleOrder() {
            let start = Date(timeIntervalSince1970: 1_776_387_600)
            let ended = event(id: "ended", platform: CalendarEventPlatform.googleCalendar, start: start, minutes: 30)
            let later = event(
                id: "later",
                platform: CalendarEventPlatform.googleCalendar,
                start: start.addingTimeInterval(7200),
                minutes: 30
            )
            let inProgress = event(id: "in-progress", platform: CalendarEventPlatform.googleCalendar, start: start, minutes: 120)
            let store = FakeCalendarEventSourceStore(source: .google, events: [later, ended, inProgress])
            let coordinator = CalendarSourceCoordinator(stores: [store])
            let filter = CalendarEventFilter(
                includesAllDayEvents: true,
                includesEventsWithoutOtherAttendees: true,
                includesEventsWithoutConferenceURI: true,
                includesUnconfirmedEvents: true,
                includesDeclinedEvents: true,
                includesOutOfOfficeEvents: true
            )

            let beforeStart = coordinator.visibleUpcomingEvents(for: [.google], filter: filter, now: start.addingTimeInterval(-60))
            #expect(beforeStart.map(\.id) == ["ended", "in-progress", "later"])

            let afterFirstEnds = coordinator.visibleUpcomingEvents(for: [.google], filter: filter, now: start.addingTimeInterval(1800))
            #expect(afterFirstEnds.map(\.id) == ["in-progress", "later"])

            #expect(coordinator.visibleUpcomingEvents(for: [.macOS], filter: filter, now: start).isEmpty)

            // The schedule's "nothing matches your filters" check reads this list, so ended events must not count.
            let afterAllEnd = start.addingTimeInterval(3 * 3600)
            #expect(coordinator.upcomingEvents(for: [.google], now: afterAllEnd).isEmpty)
            #expect(coordinator.upcomingEvents(for: [.google], now: start).map(\.id) == ["later", "ended", "in-progress"])
        }

        @Test
        func updatesOnlyWhenASourcePublishesChangedEvents() async {
            let originalEvent = event(id: "original", platform: CalendarEventPlatform.googleCalendar)
            let updatedEvent = event(id: "updated", platform: CalendarEventPlatform.googleCalendar)
            let store = FakeCalendarEventSourceStore(source: .google, events: [originalEvent])
            let coordinator = CalendarSourceCoordinator(stores: [store])
            var publicationCount = 0
            var previous = coordinator.eventsBySource
            let cancellable = MainActorObservation(read: { coordinator.eventsBySource }, receive: { value in
                if previous != value { publicationCount += 1
                    previous = value
                }
            })

            store.replaceEvents([originalEvent])
            store.replaceEvents([updatedEvent])

            #expect(await pollUntil { publicationCount == 1 })
            #expect(coordinator.events(for: [.google]) == [updatedEvent])
            withExtendedLifetime(cancellable) {}
        }

        @Test
        func refreshesEnabledSourcesConcurrently() async {
            let blockedStore = FakeCalendarEventSourceStore(source: .google, events: [], blocksRefresh: true)
            let otherStore = FakeCalendarEventSourceStore(source: .macOS, events: [])
            let coordinator = CalendarSourceCoordinator(stores: [blockedStore, otherStore])

            let refresh = Task { await coordinator.refreshEnabledSources([.google, .macOS]) }
            await blockedStore.waitUntilRefreshStarts()
            await otherStore.waitUntilRefreshStarts()

            #expect(otherStore.refreshCallCount == 1)
            blockedStore.resumeRefresh()
            await refresh.value
        }

        @Test
        func tracksLoadedStateWithoutAnEventChange() async {
            let store = FakeCalendarEventSourceStore(source: .google, events: [], isLoaded: false)
            let coordinator = CalendarSourceCoordinator(stores: [store])
            var publicationCount = 0
            var previous = coordinator.loadedSources
            let cancellable = MainActorObservation(read: { coordinator.loadedSources }, receive: { value in
                if previous != value { publicationCount += 1
                    previous = value
                }
            })

            store.setLoaded(true)

            #expect(await pollUntil { publicationCount == 1 })
            #expect(coordinator.loadedSources == [.google])
            withExtendedLifetime(cancellable) {}
        }

        @Test
        func unloadedEventsStayDisplayOnlyUntilFreshLoadingCompletes() async throws {
            let database = try AppDatabaseManager(path: ":memory:")
            let workspace = WorkspaceRecord(id: .v7(), path: nil, name: "Local", createdAt: .now, lastOpenedAt: .now)
            let original = event(id: "saved", platform: CalendarEventPlatform.googleCalendar, icalUid: "linked")
            let cached = event(id: "stale", platform: CalendarEventPlatform.googleCalendar, icalUid: "linked")
            let fresh = event(id: "fresh", platform: CalendarEventPlatform.googleCalendar, icalUid: "linked")
            try await database.dbQueue.write { db in
                try workspace.insert(db)
                try CalendarEventRecord.upsert(event: original, now: .now, in: db)
                try MeetingRecord(
                    id: .v7(), workspaceId: workspace.id, name: "Meeting", createdAt: .now, updatedAt: .now,
                    calendarEventIcalUid: "linked", calendarEventRecurrenceId: ""
                ).insert(db)
            }
            let store = FakeCalendarEventSourceStore(source: .google, events: [cached], isLoaded: false)
            let coordinator = CalendarSourceCoordinator(stores: [store], dbQueue: database.dataStore)
            await coordinator.refreshEnabledSources([.google])
            await coordinator.waitForPersistence()

            #expect(coordinator.events(for: [.google]) == [cached])
            try await database.dbQueue.read { db in
                let linked = try CalendarEventRecord.fetch(key: CalendarEventKey(icalUid: "linked", recurrenceId: ""), in: db)
                #expect(linked?.title == "saved")
            }
            store.replaceEvents([fresh])
            await coordinator.waitForPersistence()
            try await database.dbQueue.read { db in
                let linked = try CalendarEventRecord.fetch(key: CalendarEventKey(icalUid: "linked", recurrenceId: ""), in: db)
                #expect(linked?.title == "saved")
            }

            store.setLoaded(true)
            await coordinator.waitForPersistence()
            try await database.dbQueue.read { db in
                let linked = try CalendarEventRecord.fetch(key: CalendarEventKey(icalUid: "linked", recurrenceId: ""), in: db)
                #expect(linked?.title == "fresh")
            }
            store.setLoaded(false)
            store.replaceEvents([cached])
            await coordinator.waitForPersistence()
            try await database.dbQueue.read { db in
                let linked = try CalendarEventRecord.fetch(key: CalendarEventKey(icalUid: "linked", recurrenceId: ""), in: db)
                #expect(linked?.title == "fresh")
            }
        }

        private func event(
            id: String,
            platform: String,
            icalUid: String? = nil,
            participants: [CalendarParticipant] = [],
            start: Date = Date(timeIntervalSince1970: 1_776_387_600),
            minutes: Double = 60
        ) -> CalendarEvent {
            CalendarEvent(
                id: id,
                calendarID: "calendar",
                calendarName: "Calendar",
                calendarColorHex: nil,
                platform: platform,
                platformId: id,
                title: id,
                description: "",
                icalUid: icalUid,
                startDate: start,
                endDate: start.addingTimeInterval(minutes * 60),
                isAllDay: false,
                participants: participants,
                conferenceURI: nil
            )
        }
    }

    @MainActor
    @Observable
    private final class FakeCalendarEventSourceStore: CalendarEventSourceStore {
        let source: CalendarSource
        private(set) var upcomingEvents: [CalendarEvent]
        private(set) var isLoaded: Bool
        private(set) var refreshCallCount = 0
        private let blocksRefresh: Bool
        private var refreshStartWaiter: CheckedContinuation<Void, Never>?
        private var refreshContinuation: CheckedContinuation<Void, Never>?

        init(source: CalendarSource, events: [CalendarEvent], isLoaded: Bool = true, blocksRefresh: Bool = false) {
            self.source = source
            upcomingEvents = events
            self.isLoaded = isLoaded
            self.blocksRefresh = blocksRefresh
        }

        func refreshIfNeeded(force _: Bool) async {
            refreshCallCount += 1
            refreshStartWaiter?.resume()
            refreshStartWaiter = nil
            if blocksRefresh {
                await withCheckedContinuation { refreshContinuation = $0 }
            }
        }

        func replaceEvents(_ events: [CalendarEvent]) {
            guard upcomingEvents != events else { return }
            upcomingEvents = events
        }

        func setLoaded(_ isLoaded: Bool) {
            self.isLoaded = isLoaded
        }

        func waitUntilRefreshStarts() async {
            guard refreshCallCount == 0 else { return }
            await withCheckedContinuation { refreshStartWaiter = $0 }
        }

        func resumeRefresh() {
            refreshContinuation?.resume()
            refreshContinuation = nil
        }
    }
#endif
