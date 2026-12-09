import Foundation

/// 自動録音を一度だけ試みるカレンダー予定の開催回。
package struct CalendarAutoRecordingSelection: Codable, Equatable, Sendable {
    package let eventID: CalendarAutoRecordingEventID
    package let startDate: Date
    package let endDate: Date

    package init(event: CalendarEvent) {
        self.init(eventID: CalendarAutoRecordingEventID(event: event), startDate: event.startDate, endDate: event.endDate)
    }

    package init(eventID: CalendarAutoRecordingEventID, startDate: Date, endDate: Date) {
        self.eventID = eventID
        self.startDate = startDate
        self.endDate = endDate
    }
}
