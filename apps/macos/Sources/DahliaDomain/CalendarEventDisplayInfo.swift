import DahliaFoundation
import Foundation

package struct CalendarEventDisplayInfo: Equatable {
    package let title: String
    package let description: String
    package let startDate: Date
    package let endDate: Date
    package let isAllDay: Bool

    package var resolvedTitle: String {
        title.nilIfBlank ?? L10n.newMeeting
    }

    package init(
        title: String,
        description: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool
    ) {
        self.title = title
        self.description = description
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
    }
}

package extension CalendarEventDisplayInfo {
    init(event: CalendarEvent) {
        self.init(
            title: event.title,
            description: event.description,
            startDate: event.startDate,
            endDate: event.endDate,
            isAllDay: event.isAllDay
        )
    }
}
