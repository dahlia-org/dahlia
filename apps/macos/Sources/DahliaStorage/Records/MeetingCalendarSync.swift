import DahliaFoundation
import Foundation
import GRDB

package extension MeetingCalendarSync {
    static func fetch(meetingId: UUID, in db: Database) throws -> Self? {
        try Data.fetchOne(db, sql: "SELECT calendarSyncMetadata FROM meetings WHERE id = ?", arguments: [meetingId])
            .map { try StoredValueJSON.decoder.decode(Self.self, from: $0) }
    }

    func save(meetingId: UUID, in db: Database) throws {
        try db.execute(
            sql: "UPDATE meetings SET calendarSyncMetadata = ? WHERE id = ?",
            arguments: [StoredValueJSON.encoder.encode(self), meetingId]
        )
    }

    static func recordChange(from previous: CalendarEventRecord?, to event: CalendarEventRecord, in db: Database) throws {
        guard previous.map(Event.init) != Event(event) else { return }
        let meetingIds = try UUID.fetchAll(db, sql: """
        SELECT id FROM meetings WHERE calendar_event_ical_uid = ? AND calendar_event_recurrence_id = ?
        """, arguments: [event.icalUid, event.recurrenceId])
        let updated = Self(icalUid: event.icalUid, recurrenceId: event.recurrenceId, calendarEvent: Event(event))
        for meetingId in meetingIds {
            if let current = try fetch(meetingId: meetingId, in: db) {
                guard current.icalUid == event.icalUid, current.recurrenceId == event.recurrenceId,
                      current != updated else { continue }
            }
            try updated.save(meetingId: meetingId, in: db)
        }
    }
}
