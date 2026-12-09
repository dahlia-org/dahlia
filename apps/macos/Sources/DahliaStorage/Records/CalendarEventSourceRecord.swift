import DahliaFoundation
import Foundation
import GRDB

package struct CalendarEventSourceRecord: Codable, Equatable, Sendable {
    package var platform: String
    package var calendarId: String
    package var platformId: String
    package var icalUid: String
    package var recurrenceId: String
    package var createdAt: Date
    package var updatedAt: Date

    package enum CodingKeys: String, CodingKey {
        case platform
        case calendarId = "calendar_id"
        case platformId = "platform_id"
        case icalUid = "ical_uid"
        case recurrenceId = "recurrence_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    package init(
        platform: String,
        calendarId: String,
        platformId: String,
        icalUid: String,
        recurrenceId: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.platform = platform
        self.calendarId = calendarId
        self.platformId = platformId
        self.icalUid = icalUid
        self.recurrenceId = recurrenceId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

extension CalendarEventSourceRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "calendar_event_sources"
}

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
