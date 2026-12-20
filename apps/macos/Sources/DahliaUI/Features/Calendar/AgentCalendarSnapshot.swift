import DahliaCalendar
import DahliaDomain
import DahliaFoundation
import Foundation

package extension AgentCalendarSnapshot {
    @MainActor static func current(
        enabledSources overrideSources: Set<CalendarSource>? = nil,
        providers: CalendarProviderCollection,
        macCalendar: MacCalendarStore? = nil,
        preferences: PreferencesStore? = nil
    ) -> Self {
        let enabledSources = overrideSources ?? preferences?.read { CalendarPreferences.enabledSources(in: $0) } ?? []
        var snapshot = Self(selectedProviders: [])
        if enabledSources.contains(.google) {
            snapshot.selectedProviders = providers.enabledIDs
            snapshot.successfulProviders = providers.successfullyLoadedProviderIDs
            snapshot.events = providers.loadedEvents.filter { snapshot.successfulProviders.contains(provider(for: $0)) }
            snapshot.providers = providers.enabledConnections.map { Provider(id: $0.id, name: $0.displayName) }
        }
        if enabledSources.contains(.macOS), let mac = macCalendar {
            snapshot.selectedProviders?.insert(CalendarEventPlatform.macOSCalendar)
            snapshot.providers.append(Provider(
                id: CalendarEventPlatform.macOSCalendar, name: "Apple Calendar",
                calendars: mac.isAuthorized ? mac.availableCalendars.filter { mac.selectedCalendarIDs.contains($0.id) } : []
            ))
            if mac.hasFetchedEvents {
                snapshot.successfulProviders.insert(CalendarEventPlatform.macOSCalendar)
                snapshot.events += mac.loadedEvents
            }
        }
        let google = enabledSources.contains(.google) ? providers : nil
        let mac = enabledSources.contains(.macOS) ? macCalendar : nil
        snapshot.fetchEvents = { @MainActor start, end, requestedProvider in
            let googleRevision = google?.readRevision
            var result: (events: [CalendarEvent], providers: Set<String>) = ([], [])
            if requestedProvider != CalendarEventPlatform.macOSCalendar {
                result = await google?.events(from: start, to: end, providerID: requestedProvider) ?? ([], [])
            }
            if requestedProvider == nil || requestedProvider == CalendarEventPlatform.macOSCalendar,
               let events = try? await mac?.events(from: start, to: end) {
                result.events += events
                result.providers.insert(CalendarEventPlatform.macOSCalendar)
            }
            let currentSources = overrideSources ?? preferences?.read { CalendarPreferences.enabledSources(in: $0) } ?? []
            if !currentSources.contains(.google) || googleRevision != google?.readRevision {
                result.events.removeAll { Self.provider(for: $0) != CalendarEventPlatform.macOSCalendar }
                result.providers = result.providers.intersection([CalendarEventPlatform.macOSCalendar])
            }
            if !currentSources.contains(.macOS) {
                result.events.removeAll { Self.provider(for: $0) == CalendarEventPlatform.macOSCalendar }
                result.providers.remove(CalendarEventPlatform.macOSCalendar)
            }
            return result
        }
        return snapshot
    }
}
