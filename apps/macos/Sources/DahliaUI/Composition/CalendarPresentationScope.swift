import DahliaAI
import DahliaCalendar
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaProviderAccounts

@MainActor
package struct CalendarPresentationScope {
    package let calendarProviders: CalendarProviderCollection
    package let macCalendar: MacCalendarStore
    package let calendarSources: CalendarSourceCoordinator
    package let calendarReservations: CalendarAutoRecordingStore
    package let menuBarCalendarViewModel: MenuBarCalendarViewModel

    package init(
        calendarProviders: CalendarProviderCollection,
        macCalendar: MacCalendarStore,
        calendarSources: CalendarSourceCoordinator,
        calendarReservations: CalendarAutoRecordingStore,
        menuBarCalendarViewModel: MenuBarCalendarViewModel
    ) {
        self.calendarProviders = calendarProviders
        self.macCalendar = macCalendar
        self.calendarSources = calendarSources
        self.calendarReservations = calendarReservations
        self.menuBarCalendarViewModel = menuBarCalendarViewModel
    }
}
