import DahliaFoundation
import Foundation

/// A value snapshot only: calendar stores keep authentication, refresh, and their event projections.
package struct AgentCalendarSnapshot: Sendable {
    package var events: [CalendarEvent] = []
    package var successfulProviders: Set<String> = []
    /// Nil means selection is unknown; failed selected providers still belong to this set.
    package var selectedProviders: Set<String>?
    /// The selected providers. Agents write only Apple Calendar: Google, signed in directly or through Databricks, only reads.
    package var providers: [Provider] = []
    /// Set by `current()`: reads the enabled providers for any range now, beyond the seven days the stores keep.
    package var fetchEvents: (@Sendable (Date, Date) async -> (events: [CalendarEvent], providers: Set<String>))?

    package init(
        events: [CalendarEvent] = [],
        successfulProviders: Set<String> = [],
        selectedProviders: Set<String>? = nil,
        providers: [Provider] = [],
        fetchEvents: (@Sendable (Date, Date) async -> (events: [CalendarEvent], providers: Set<String>))? = nil
    ) {
        self.events = events
        self.successfulProviders = successfulProviders
        self.selectedProviders = selectedProviders
        self.providers = providers
        self.fetchEvents = fetchEvents
    }

    package struct Provider: Sendable {
        package var id: String
        package var name: String
        /// Apple Calendar only: the calendars the user selected, which agents may write.
        package var calendars: [CalendarListItem] = []

        package var isWritable: Bool { id == CalendarEventPlatform.macOSCalendar }
        package init(id: String, name: String, calendars: [CalendarListItem] = []) {
            self.id = id
            self.name = name
            self.calendars = calendars
        }
    }

    package static func provider(for event: CalendarEvent) -> String { event.providerID ?? event.platform }

}
