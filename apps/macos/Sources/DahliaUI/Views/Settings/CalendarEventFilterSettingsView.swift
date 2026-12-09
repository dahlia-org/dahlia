import DahliaFoundation
import SwiftUI

package struct CalendarEventFilterSettingsView: View {
    @Bindable var settings: AppSettings

    package var body: some View {
        Section {
            Toggle(isOn: $settings.includesAllDayCalendarEvents) {
                Text(L10n.calendarFilterAllDayEvents)
                Text(L10n.calendarIncludeAllDayEventsDescription)
            }
            .toggleStyle(.dahliaCheckbox)

            Toggle(isOn: $settings.includesCalendarEventsWithoutOtherAttendees) {
                Text(L10n.calendarFilterUserOnlyEvents)
                Text(L10n.calendarIncludeUserOnlyEventsDescription)
            }
            .toggleStyle(.dahliaCheckbox)

            Toggle(isOn: $settings.includesCalendarEventsWithoutConferenceURI) {
                Text(L10n.calendarFilterEventsWithoutMeetingURL)
                Text(L10n.calendarIncludeEventsWithoutMeetingURLDescription)
            }
            .toggleStyle(.dahliaCheckbox)

            Toggle(isOn: $settings.includesUnconfirmedCalendarEvents) {
                Text(L10n.calendarFilterUnconfirmedEvents)
                Text(L10n.calendarIncludeUnconfirmedEventsDescription)
            }
            .toggleStyle(.dahliaCheckbox)

            Toggle(isOn: $settings.includesDeclinedCalendarEvents) {
                Text(L10n.calendarFilterDeclinedEvents)
                Text(L10n.calendarIncludeDeclinedEventsDescription)
            }
            .toggleStyle(.dahliaCheckbox)

            Toggle(isOn: $settings.includesOutOfOfficeCalendarEvents) {
                Text(L10n.calendarFilterOutOfOfficeEvents)
                Text(L10n.calendarIncludeOutOfOfficeEventsDescription)
            }
            .toggleStyle(.dahliaCheckbox)
        } header: {
            Text(L10n.calendarEventsToInclude)
                .font(.dahliaSectionHeader)
        } footer: {
            Text(L10n.calendarEventsToIncludeDescription)
        }
    }
}
