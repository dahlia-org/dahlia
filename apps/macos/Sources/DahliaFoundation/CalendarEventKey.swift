import Foundation

/// iCalendar の UID と RECURRENCE-ID で特定される予定の論理キー。
package struct CalendarEventKey: Hashable, Codable, Sendable {
    package let icalUid: String
    package let recurrenceId: String

    package init(icalUid: String, recurrenceId: String) {
        self.icalUid = icalUid
        self.recurrenceId = recurrenceId
    }

    package init?(icalUid: String?, recurrenceId: String) {
        guard let icalUid = icalUid?.nilIfBlank else { return nil }
        self.init(icalUid: icalUid, recurrenceId: recurrenceId)
    }
}
