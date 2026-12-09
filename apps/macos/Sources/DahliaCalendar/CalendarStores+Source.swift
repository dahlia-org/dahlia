import DahliaDomain
import DahliaFoundation

package extension GoogleCalendarStore {
    var source: CalendarSource { .google }
    var isLoaded: Bool { state == .loaded }

}

package extension MacCalendarStore {
    var source: CalendarSource { .macOS }
    var isLoaded: Bool { state == .loaded }

}
