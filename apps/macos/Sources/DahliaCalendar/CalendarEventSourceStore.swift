import DahliaDomain
import DahliaFoundation
import Observation

@MainActor
package protocol CalendarEventSourceStore: AnyObject, Observable, Sendable {
    var source: CalendarSource { get }
    var upcomingEvents: [CalendarEvent] { get }
    var isLoaded: Bool { get }
    var loadedEvents: [CalendarEvent] { get }

    func refreshIfNeeded(force: Bool) async
}

package extension CalendarEventSourceStore {
    var loadedEvents: [CalendarEvent] { isLoaded ? upcomingEvents : [] }
}
