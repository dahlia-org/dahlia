import DahliaDomain
import DahliaFoundation
import Foundation
import Observation

@MainActor
@Observable
package final class MenuBarCalendarViewModel {
    package private(set) var currentDate: Date
    package private(set) var agenda: MenuBarCalendarAgenda

    private let settings: AppSettings
    private let calendarSourceCoordinator: CalendarSourceCoordinator
    private var loadedSources: Set<CalendarSource>
    @ObservationIgnored private var inputObservation: MainActorObservation<Inputs>?

    package var allEnabledSourcesAreLoaded: Bool {
        CalendarSourceCoordinator.allSourcesAreLoaded(
            settings.enabledCalendarSources,
            loadedSources: loadedSources
        )
    }

    package init(
        settings: AppSettings = AppSettings(),
        calendarSourceCoordinator: CalendarSourceCoordinator
    ) {
        let now = Date.now
        self.settings = settings
        self.calendarSourceCoordinator = calendarSourceCoordinator
        self.currentDate = now
        self.loadedSources = calendarSourceCoordinator.loadedSources
        self.agenda = Self.makeAgenda(
            settings: settings,
            events: calendarSourceCoordinator.events(for: settings.enabledCalendarSources),
            now: now
        )
        observeCalendarInputs()
    }

    isolated deinit { inputObservation?.cancel() }

    package func runRefreshLoop() async {
        while !Task.isCancelled {
            currentDate = .now
            rebuildAgenda()
            if settings.menuBarCalendarEnabled {
                await refreshEnabledSources()
            }

            do {
                try await Task.sleep(for: refreshDelay(from: currentDate))
            } catch {
                return
            }
        }
    }

    private struct Inputs {
        package var preferenceRevision: UInt64
        package var events: [CalendarSource: [CalendarEvent]]
        package var loadedSources: Set<CalendarSource>
        package var readinessRevision: UInt64

        package init(
            preferenceRevision: UInt64,
            events: [CalendarSource: [CalendarEvent]],
            loadedSources: Set<CalendarSource>,
            readinessRevision: UInt64
        ) {
            self.preferenceRevision = preferenceRevision
            self.events = events
            self.loadedSources = loadedSources
            self.readinessRevision = readinessRevision
        }
    }

    private func observeCalendarInputs() {
        let settings = settings
        let coordinator = calendarSourceCoordinator
        inputObservation = MainActorObservation(read: {
            Inputs(
                preferenceRevision: settings.preferences.observationRevision,
                events: coordinator.eventsBySource,
                loadedSources: coordinator.loadedSources,
                readinessRevision: coordinator.readinessRevision
            )
        }, receive: { [weak self] inputs in
            self?.loadedSources = inputs.loadedSources
            self?.rebuildAgenda()
        })
    }

    private func rebuildAgenda() {
        agenda = Self.makeAgenda(
            settings: settings,
            events: calendarSourceCoordinator.events(for: settings.enabledCalendarSources),
            now: currentDate
        )
    }

    private func refreshDelay(from now: Date) -> Duration {
        let nextMinute = Date(timeIntervalSinceReferenceDate: (floor(now.timeIntervalSinceReferenceDate / 60) + 1) * 60)
        let eventTransitions = [agenda.featuredEvent?.startDate, agenda.featuredEvent?.endDate]
            .compactMap(\.self)
            .filter { $0 > now }
        let nextUpdate = eventTransitions.min().map { min($0, nextMinute) } ?? nextMinute
        return .seconds(max(0.1, nextUpdate.timeIntervalSince(now)))
    }

    private static func makeAgenda(
        settings: AppSettings,
        events: [CalendarEvent],
        now: Date
    ) -> MenuBarCalendarAgenda {
        MenuBarCalendarAgenda(
            events: events,
            filter: settings.calendarEventFilter,
            now: now
        )
    }

    private func refreshEnabledSources() async {
        await calendarSourceCoordinator.refreshEnabledSources(settings.enabledCalendarSources)
    }
}
