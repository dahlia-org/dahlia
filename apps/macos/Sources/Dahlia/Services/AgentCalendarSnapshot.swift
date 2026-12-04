import Foundation

/// A value snapshot only: calendar stores keep authentication, refresh, and their event projections.
struct AgentCalendarSnapshot: Sendable {
    var events: [CalendarEvent] = []
    var successfulProviders: Set<String> = []
    /// Nil means selection is unknown; failed selected providers still belong to this set.
    var selectedProviders: Set<String>?
    /// The selected providers. Agents write only Apple Calendar: Google, signed in directly or through Databricks, only reads.
    var providers: [Provider] = []
    /// Set by `current()`: reads the enabled providers for any range now, beyond the seven days the stores keep.
    var fetchEvents: (@Sendable (Date, Date) async -> (events: [CalendarEvent], providers: Set<String>))?

    struct Provider: Sendable {
        var id: String
        var name: String
        /// Apple Calendar only: the calendars the user selected, which agents may write.
        var calendars: [CalendarListItem] = []

        var isWritable: Bool { id == CalendarEventPlatform.macOSCalendar }
    }

    static func provider(for event: CalendarEvent) -> String { event.providerID ?? event.platform }

    @MainActor static func current(
        enabledSources overrideSources: Set<CalendarSource>? = nil,
        providers: CalendarProviderCollection = .shared
    ) -> Self {
        let enabledSources = overrideSources ?? AppSettings.enabledCalendarSources(in: .standard)
        var snapshot = Self(selectedProviders: [])
        if enabledSources.contains(.google) {
            snapshot.selectedProviders = providers.enabledIDs
            snapshot.successfulProviders = providers.successfullyLoadedProviderIDs
            snapshot.events = providers.loadedEvents.filter { snapshot.successfulProviders.contains(provider(for: $0)) }
            snapshot.providers = providers.enabledConnections.map { Provider(id: $0.id, name: $0.displayName) }
        }
        if enabledSources.contains(.macOS) {
            snapshot.selectedProviders?.insert(CalendarEventPlatform.macOSCalendar)
            let mac = MacCalendarStore.shared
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
        let mac = enabledSources.contains(.macOS) ? MacCalendarStore.shared : nil
        snapshot.fetchEvents = { @MainActor start, end in
            let googleRevision = google?.readRevision
            var result: (events: [CalendarEvent], providers: Set<String>) = await google?.events(from: start, to: end) ?? ([], [])
            if let events = try? await mac?.events(from: start, to: end) {
                result.events += events
                result.providers.insert(CalendarEventPlatform.macOSCalendar)
            }
            let currentSources = overrideSources ?? AppSettings.enabledCalendarSources(in: .standard)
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
