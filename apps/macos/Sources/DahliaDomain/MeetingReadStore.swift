import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct MeetingReadStore: Sendable {
    let database: DatabaseReadAccess

    package init(database: any DatabaseReader) {
        self.database = DatabaseReadAccess(reader: database)
    }

    package func fetchMeeting(id: UUID) throws -> MeetingRecord? {
        try database.read { db in
            try MeetingRecord.fetchOne(db, key: id)
        }
    }

    package struct SummaryContext: Sendable {
        package let meeting: MeetingRecord?
        package let project: ProjectRecord?
        package let recordingSessions: [RecordingSessionRecord]
    }

    package func fetchSummaryContext(meetingID: UUID) async throws -> SummaryContext {
        try await database.read { db in try Self.summaryContext(meetingID: meetingID, in: db) }
    }

    package func fetchSummaryContext(meetingID: UUID) throws -> SummaryContext {
        try database.read { db in try Self.summaryContext(meetingID: meetingID, in: db) }
    }

    private static func summaryContext(meetingID: UUID, in db: Database) throws -> SummaryContext {
        let meeting = try MeetingRecord.fetchOne(db, key: meetingID)
        return try SummaryContext(
            meeting: meeting,
            project: meeting?.projectId.flatMap { try ProjectRecord.fetchResolved(id: $0, in: db) },
            recordingSessions: RecordingSessionRecord
                .filter(Column("meetingId") == meetingID)
                .order(Column("offsetSeconds").asc, Column("startedAt").asc)
                .fetchAll(db)
        )
    }

    package func fetchTagsForMeeting(id meetingId: UUID) throws -> [TagRecord] {
        try database.read { db in
            try TagRecord.fetchAll(
                db,
                sql: """
                SELECT t.*
                FROM tags t
                INNER JOIN meeting_tags mt ON mt.tagId = t.id
                WHERE mt.meetingId = ?
                ORDER BY t.name ASC
                """,
                arguments: [meetingId]
            )
        }
    }

    package func fetchSegments(forMeetingId meetingId: UUID) throws -> [TranscriptContent] {
        try database.read { db in
            try TextContentAccess.transcript(meetingId: meetingId, in: db)
        }
    }

    package func fetchTranscriptPage(
        forMeetingId meetingId: UUID,
        direction: TranscriptPageDirection,
        limit: Int
    ) throws -> TranscriptWindow {
        guard limit > 0 else {
            return TranscriptWindow(segments: [], hasEarlier: false, hasLater: false)
        }
        let pageLimit = min(limit, Int.max - 1)
        let fetchLimit = pageLimit + 1

        return try database.read { db in
            let records: [TranscriptContent]
            let hasEarlier: Bool
            let hasLater: Bool

            switch direction {
            case .latest:
                let fetched = try TextContentAccess.transcript(
                    meetingId: meetingId, order: .reverse, confirmedOnly: true, limit: fetchLimit, in: db
                )
                hasEarlier = fetched.count > pageLimit
                hasLater = false
                records = Array(fetched.prefix(pageLimit).reversed())

            case .earliest:
                let fetched = try TextContentAccess.transcript(
                    meetingId: meetingId, confirmedOnly: true, limit: fetchLimit, in: db
                )
                hasEarlier = false
                hasLater = fetched.count > pageLimit
                records = Array(fetched.prefix(pageLimit))

            case let .before(cursor):
                let fetched = try TextContentAccess.transcript(
                    meetingId: meetingId, order: .reverse,
                    position: .init(id: cursor.id, startTime: cursor.startTime),
                    confirmedOnly: true, limit: fetchLimit, in: db
                )
                hasEarlier = fetched.count > pageLimit
                hasLater = true
                records = Array(fetched.prefix(pageLimit).reversed())

            case let .after(cursor), let .startingAt(cursor):
                let inclusive = if case .startingAt = direction { true } else { false }
                let fetched = try TextContentAccess.transcript(
                    meetingId: meetingId, position: .init(id: cursor.id, startTime: cursor.startTime),
                    inclusive: inclusive, confirmedOnly: true, limit: fetchLimit, in: db
                )
                hasEarlier = try Bool.fetchOne(
                    db,
                    sql: """
                    SELECT EXISTS(SELECT 1 FROM transcript_segments
                    WHERE meetingId = ?
                      AND (startedAt < ? OR (startedAt = ? AND id \(inclusive ? "<" : "<=") ?)))
                    """,
                    arguments: [meetingId, cursor.startTime, cursor.startTime, cursor.id]
                ) ?? false
                hasLater = fetched.count > pageLimit
                records = Array(fetched.prefix(pageLimit))
            }

            return TranscriptWindow(
                segments: records.map(TranscriptSegment.init(from:)),
                hasEarlier: hasEarlier,
                hasLater: hasLater
            )
        }
    }

    package func hasTranscriptSegments(forMeetingId meetingId: UUID) throws -> Bool {
        try database.read { db in
            try Bool.fetchOne(
                db,
                sql: """
                SELECT EXISTS(
                    SELECT 1 FROM transcript_segments
                    WHERE meetingId = ?
                )
                """,
                arguments: [meetingId]
            ) ?? false
        }
    }

    package func fetchScreenshots(forMeetingId meetingId: UUID) throws -> [MeetingScreenshotRecord] {
        try database.read { db in
            try MeetingScreenshotRecord
                .select(sql: MeetingScreenshotRecord.metadataSelection)
                .filter(Column("meetingId") == meetingId)
                .order(Column("capturedAt").asc)
                .fetchAll(db)
        }
    }

    package func fetchSummaryScreenshots(forMeetingId meetingId: UUID) throws -> [MeetingScreenshotRecord] {
        try database.read { db in
            try MeetingScreenshotRecord
                .select(sql: MeetingScreenshotRecord.metadataSelection)
                .filter(Column("meetingId") == meetingId)
                .filter(sql: """
                NOT EXISTS (SELECT 1 FROM files WHERE files.id = meeting_images.fileId
                    AND json_extract(files.metadata, '$.informativeReason') IS NOT NULL)
                """)
                .order(Column("capturedAt").asc)
                .fetchAll(db)
        }
    }

    package func fetchSummary(forMeetingId meetingId: UUID) throws -> SummaryContent? {
        try database.read { db in
            try SummaryContent.fetchOne(db, key: meetingId)
        }
    }

    package func fetchSummaryWorkspaceRelativePath(forMeetingId meetingId: UUID) throws -> String? {
        try database.read { db in
            try SummaryExportRecord.fetchOne(meetingId: meetingId, type: .workspace, in: db)?.workspaceRelativePath
        }
    }

    package func fetchSummaryExport(
        forMeetingId meetingId: UUID,
        type: SummaryExportType
    ) throws -> SummaryExportRecord? {
        try database.read { db in
            try SummaryExportRecord.fetchOne(meetingId: meetingId, type: type, in: db)
        }
    }

    package func fetchCalendarEvent(forMeetingId meetingId: UUID) throws -> CalendarEventRecord? {
        try database.read { db in
            let meeting = try MeetingRecord.fetchOne(db, key: meetingId)
            return try Self.fetchCalendarEvent(for: meeting, in: db)
        }
    }

    package func fetchChatContext(
        id meetingId: UUID
    ) async throws -> (meeting: MeetingRecord?, calendarEvent: CalendarEventRecord?) {
        try await database.read { db in
            let meeting = try MeetingRecord.fetchOne(db, key: meetingId)
            let calendarEvent = try Self.fetchCalendarEvent(for: meeting, in: db)
            return (meeting, calendarEvent)
        }
    }

    package func fetchMeetingDetail(id meetingId: UUID) throws -> MeetingDetail {
        try database.read { db in
            let meeting = try MeetingRecord.fetchOne(db, key: meetingId)
            let calendarEvent = try Self.fetchCalendarEvent(for: meeting, in: db)
            let recordingSessions = try RecordingSessionRecord
                .filter(Column("meetingId") == meetingId)
                .order(Column("offsetSeconds").asc, Column("startedAt").asc)
                .fetchAll(db)
            let screenshots = try MeetingScreenshotRecord
                .select(sql: MeetingScreenshotRecord.metadataSelection)
                .filter(Column("meetingId") == meetingId)
                .order(Column("capturedAt").asc)
                .fetchAll(db)
            let note = try MeetingNoteRecord.fetchOne(db, key: meetingId)
            let summaryContent = try TextContentAccess.availability(entity: .summary, id: meetingId, in: db)
            let transcriptContent = try TextContentAccess.availability(entity: .transcript, id: meetingId, in: db)
            let summary = try TextContentAccess.cachedSummary(meetingId: meetingId, in: db)
            let summaryExports = try SummaryExportRecord
                .filter(Column("meetingId") == meetingId)
                .fetchAll(db)
            return MeetingDetail(
                meeting: meeting,
                calendarEvent: calendarEvent,
                recordingSessions: recordingSessions,
                screenshots: screenshots,
                note: note,
                summary: summary,
                summaryContent: summaryContent,
                transcriptContent: transcriptContent,
                summaryExports: summaryExports
            )
        }
    }

    private static func fetchCalendarEvent(
        for meeting: MeetingRecord?,
        in db: Database
    ) throws -> CalendarEventRecord? {
        guard let icalUid = meeting?.calendarEventIcalUid,
              let recurrenceId = meeting?.calendarEventRecurrenceId
        else { return nil }
        return try CalendarEventRecord.fetch(
            key: CalendarEventKey(icalUid: icalUid, recurrenceId: recurrenceId),
            in: db
        )
    }

    package struct MeetingDetail: Sendable {
        package let meeting: MeetingRecord?
        package let calendarEvent: CalendarEventRecord?
        package let recordingSessions: [RecordingSessionRecord]
        package let screenshots: [MeetingScreenshotRecord]
        package let note: MeetingNoteRecord?
        package let summary: SummaryContent?
        package let summaryContent: TextContentAvailability
        package let transcriptContent: TextContentAvailability
        package let summaryExports: [SummaryExportRecord]

        package init(
            meeting: MeetingRecord? = nil,
            calendarEvent: CalendarEventRecord? = nil,
            recordingSessions: [RecordingSessionRecord],
            screenshots: [MeetingScreenshotRecord],
            note: MeetingNoteRecord? = nil,
            summary: SummaryContent? = nil,
            summaryContent: TextContentAvailability,
            transcriptContent: TextContentAvailability,
            summaryExports: [SummaryExportRecord]
        ) {
            self.meeting = meeting
            self.calendarEvent = calendarEvent
            self.recordingSessions = recordingSessions
            self.screenshots = screenshots
            self.note = note
            self.summary = summary
            self.summaryContent = summaryContent
            self.transcriptContent = transcriptContent
            self.summaryExports = summaryExports
        }
    }
}
