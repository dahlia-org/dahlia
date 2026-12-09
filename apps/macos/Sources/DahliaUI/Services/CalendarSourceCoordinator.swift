import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class CalendarSourceCoordinator {

    package private(set) var eventsBySource: [CalendarSource: [CalendarEvent]]
    package private(set) var loadedSources: Set<CalendarSource>

    package private(set) var readinessRevision: UInt64 = 0

    private let storesBySource: [CalendarSource: any CalendarEventSourceStore]
    @ObservationIgnored private var observations: [MainActorObservation<SourceSnapshot>] = []
    private var dbQueue: (any WriteDatabase)?
    private var persistedSources: Set<CalendarSource> = []
    @ObservationIgnored private var persistenceTask: Task<Void, Never>?

    package init(stores: [any CalendarEventSourceStore], dbQueue: (any WriteDatabase)? = nil) {
        storesBySource = Dictionary(uniqueKeysWithValues: stores.map { ($0.source, $0) })
        eventsBySource = Dictionary(uniqueKeysWithValues: stores.map { ($0.source, $0.upcomingEvents) })
        loadedSources = Set(stores.filter(\.isLoaded).map(\.source))
        self.dbQueue = dbQueue

        for store in stores {
            observations.append(MainActorObservation(read: {
                SourceSnapshot(events: store.upcomingEvents, isLoaded: store.isLoaded, loadedEvents: store.loadedEvents)
            }, receive: { [weak self] snapshot in
                self?.updateEvents(snapshot.events, for: store.source)
                self?.updateLoadedState(snapshot.isLoaded, for: store.source)
            }))
        }
    }

    private struct SourceSnapshot {
        package var events: [CalendarEvent]
        package var isLoaded: Bool
        package var loadedEvents: [CalendarEvent]

        package init(events: [CalendarEvent], isLoaded: Bool, loadedEvents: [CalendarEvent]) {
            self.events = events
            self.isLoaded = isLoaded
            self.loadedEvents = loadedEvents
        }
    }

    isolated deinit { for observation in observations {
        observation.cancel()
    } }

    package func stop() async {
        for observation in observations {
            observation.cancel()
        }
        observations.removeAll()
        await persistenceTask?.value
        persistedSources = []
    }

    package func configure(dbQueue: any WriteDatabase) {
        self.dbQueue = dbQueue
    }

    package func refreshEnabledSources(_ enabledSources: Set<CalendarSource>, force: Bool = false) async {
        persistedSources = enabledSources
        await withTaskGroup(of: Void.self) { group in
            for source in CalendarSource.allCases where enabledSources.contains(source) {
                guard let store = storesBySource[source] else { continue }
                group.addTask {
                    await store.refreshIfNeeded(force: force)
                }
            }
        }
        schedulePersistence()
    }

    package func events(for enabledSources: Set<CalendarSource>, requiringLoadedSources: Bool = false) -> [CalendarEvent] {
        CalendarSource.allCases
            .filter { enabledSources.contains($0) }
            .flatMap { source in
                requiringLoadedSources ? (storesBySource[source]?.loadedEvents ?? []) : (storesBySource[source]?.upcomingEvents ?? [])
            }
            .deduplicatedAcrossSources()
    }

    /// Events from the enabled sources that have not ended by `now`. The stores drop ended events only when they fetch,
    /// so every upcoming list, and every check of whether one is empty, takes the caller's clock through here.
    package func upcomingEvents(for enabledSources: Set<CalendarSource>, now: Date) -> [CalendarEvent] {
        events(for: enabledSources).filter { $0.endDate > now }
    }

    /// Upcoming events that pass the user's event filter, in schedule order.
    package func visibleUpcomingEvents(
        for enabledSources: Set<CalendarSource>,
        filter: CalendarEventFilter,
        now: Date
    ) -> [CalendarEvent] {
        upcomingEvents(for: enabledSources, now: now)
            .filter(filter.includes)
            .sorted { lhs, rhs in
                if lhs.startDate != rhs.startDate {
                    return lhs.startDate < rhs.startDate
                }
                if lhs.isAllDay != rhs.isAllDay {
                    return lhs.isAllDay
                }
                if lhs.endDate != rhs.endDate {
                    return lhs.endDate < rhs.endDate
                }
                if lhs.title != rhs.title {
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
                return lhs.id < rhs.id
            }
    }

    package static func allSourcesAreLoaded(
        _ enabledSources: Set<CalendarSource>,
        loadedSources: Set<CalendarSource>
    ) -> Bool {
        !enabledSources.isEmpty && enabledSources.isSubset(of: loadedSources)
    }

    private func updateEvents(_ events: [CalendarEvent], for source: CalendarSource) {
        guard eventsBySource[source] != events else { return }
        eventsBySource[source] = events
        guard persistedSources.contains(source) else { return }
        schedulePersistence()
    }

    private func schedulePersistence() {
        guard let dbQueue, !persistedSources.isEmpty else { return }
        let previousTask = persistenceTask
        persistenceTask = Task {
            await previousTask?.value
            // Published values have committed by the time this task runs. Each healthy connection contributes
            // independently; a failed provider's cached projection never refreshes a saved meeting.
            let snapshot = CalendarSource.allCases
                .filter { self.persistedSources.contains($0) }
                .flatMap { self.storesBySource[$0]?.loadedEvents ?? [] }
            do {
                try await CalendarEventWriteStore(database: dbQueue).refreshLinked(events: snapshot)
            } catch {
                FeatureErrorReporter.capture(error, context: ["source": "calendarEventRefreshPersistence"])
            }
        }
    }

    package func waitForPersistence() async {
        // Drain the current source snapshot even if its coalesced UI observation has not run yet.
        schedulePersistence()
        await persistenceTask?.value
    }

    private func updateLoadedState(_ isLoaded: Bool, for source: CalendarSource) {
        var updatedSources = loadedSources
        if isLoaded {
            updatedSources.insert(source)
        } else {
            updatedSources.remove(source)
        }
        // A provider can become ready while another provider in the same source category still fails.
        // Republish readiness so automatic recording can use the newly verified events immediately.
        loadedSources = updatedSources
        readinessRevision &+= 1
        schedulePersistence()
    }
}
