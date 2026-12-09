import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension CalendarEventSourceRecord {
    init(now: Date, event: CalendarEvent, key: CalendarEventKey) {
        self.init(
            platform: event.platform,
            calendarId: event.calendarID,
            platformId: event.platformId,
            icalUid: key.icalUid,
            recurrenceId: key.recurrenceId,
            createdAt: now,
            updatedAt: now
        )
    }

    static func upsert(event: CalendarEvent, key: CalendarEventKey, now: Date, in db: Database) throws {
        var record = Self(now: now, event: event, key: key)
        if let existing = try filter(Column("platform") == record.platform)
            .filter(Column("calendar_id") == record.calendarId)
            .filter(Column("platform_id") == record.platformId)
            .fetchOne(db) {
            record.createdAt = existing.createdAt
        }
        try record.save(db)
    }
}
