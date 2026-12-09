import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct MeetingWriteStore: Sendable {
    let database: any WriteDatabase

    package init(database: any WriteDatabase) {
        self.database = database
    }

    package struct Draft: Sendable {
        package let meeting: MeetingRecord
        package let calendarEvent: CalendarEvent?
        package let inheritsCalendarProject: Bool

        package init(meeting: MeetingRecord, calendarEvent: CalendarEvent? = nil, inheritsCalendarProject: Bool = false) {
            self.meeting = meeting
            self.calendarEvent = calendarEvent
            self.inheritsCalendarProject = inheritsCalendarProject
        }
    }

    package struct EditResult: Sendable {
        package let meeting: MeetingRecord
        package let projectPath: String?
        package let created: Bool
    }

    /// Creation and the first note commit together; repeated requests never replace an existing meeting.
    package func saveMeetingEdit(id: UUID, draft: Draft?, note: MeetingNoteRecord?) async throws -> EditResult {
        try await database.write { db in
            var meeting = try MeetingRecord.fetchOne(db, key: id)
            let created = meeting == nil
            if meeting == nil, let draft {
                var record = draft.meeting
                if let event = draft.calendarEvent {
                    try CalendarEventRecord.upsert(event: event, now: record.createdAt, in: db)
                }
                record.projectId = try MeetingRecord.resolvedProjectIdForNewMeeting(
                    requestedProjectId: record.projectId,
                    calendarEvent: draft.calendarEvent,
                    workspaceId: record.workspaceId,
                    allowsCalendarSeriesProjectInheritance: draft.inheritsCalendarProject,
                    in: db
                )
                try record.insert(db)
                meeting = record
            }
            guard let meeting else { throw CocoaError(.fileNoSuchFile) }
            if var note {
                if let existing = try MeetingNoteRecord.fetchOne(db, key: id) { note.createdAt = existing.createdAt }
                try note.save(db)
            }
            let path = try meeting.projectId.flatMap { try ProjectRecord.fetchResolved(id: $0, in: db)?.path }
            return EditResult(meeting: meeting, projectPath: path, created: created)
        }
    }

    package func renameMeeting(id: UUID, newName: String) async throws {
        try await database.write { db in
            if var record = try MeetingRecord.fetchOne(db, key: id) {
                record.name = newName
                record.updatedAt = .now
                try record.update(db)
            }
        }
    }

    package func addTag(name: String, toMeetingId meetingId: UUID, colorHex: String) async throws {
        try await database.write { db in
            let tagId: Int64
            if let existing = try TagRecord.filter(Column("name") == name).fetchOne(db) {
                guard let existingId = existing.id else { return }
                tagId = existingId
            } else {
                let newTag = TagRecord(name: name, colorHex: colorHex, createdAt: Date())
                try newTag.insert(db)
                tagId = db.lastInsertedRowID
            }
            try db.execute(
                sql: "INSERT OR IGNORE INTO meeting_tags (meetingId, tagId) VALUES (?, ?)",
                arguments: [meetingId, tagId]
            )
        }
    }

    package func removeTag(name: String, fromMeetingId meetingId: UUID) async throws {
        try await database.write { db in
            guard let tag = try TagRecord.filter(Column("name") == name).fetchOne(db),
                  let tagId = tag.id else { return }
            _ = try MeetingTagRecord
                .filter(Column("meetingId") == meetingId && Column("tagId") == tagId)
                .deleteAll(db)
            let count = try MeetingTagRecord.filter(Column("tagId") == tagId).fetchCount(db)
            if count == 0 {
                _ = try TagRecord.deleteOne(db, key: tagId)
            }
        }
    }

    package func upsertNote(_ note: MeetingNoteRecord) throws {
        try database.write { db in
            try note.save(db)
        }
    }

    package func deleteScreenshots(ids: Set<UUID>, meetingId: UUID) async throws -> [MeetingScreenshotRecord] {
        guard !ids.isEmpty else { return [] }
        return try await database.write { db in
            let referencedScreenshotIds = try SummaryContent.fetchOne(db, key: meetingId)?
                .loadDocument()
                .referencedScreenshotIds ?? []
            let deletableIds = ids.subtracting(referencedScreenshotIds)
            guard !deletableIds.isEmpty else { return [] }

            let deletedScreenshots = try MeetingScreenshotRecord
                .filter(deletableIds.contains(Column("id")))
                .filter(Column("meetingId") == meetingId)
                .fetchAll(db)
            guard !deletedScreenshots.isEmpty else { return [] }
            let deletedIds = Set(deletedScreenshots.map(\.id))

            _ = try MeetingAttachmentRecord
                .filter(deletedIds.contains(Column("id")))
                .deleteAll(db)
            return deletedScreenshots
        }
    }

    package func updateSummaryWorkspaceRelativePath(
        forMeetingId meetingId: UUID, relativePath: String?, expectedWorkspaceID: UUID? = nil
    ) throws {
        try database.write { db in
            if let expectedWorkspaceID {
                guard try MeetingRecord.fetchOne(db, key: meetingId)?.workspaceId == expectedWorkspaceID else {
                    throw ProjectWorkspaceError.invalidMoveDestination
                }
            }
            guard try SummaryRecord.filter(Column("meetingId") == meetingId).fetchCount(db) > 0 else { return }
            try SummaryExportRecord.setURL(
                relativePath?.nilIfBlank.flatMap(SummaryExportRecord.workspaceURL(relativePath:)),
                meetingId: meetingId,
                type: .workspace,
                in: db
            )
        }
    }

    package func upsertSummary(_ summary: SummaryContent) throws {
        try database.write { db in
            try TextContentAccess.requireComplete(entity: .summary, id: summary.meetingId, in: db)
            try summary.save(db)
        }
    }

    package func promoteSummary(meetingID: UUID, version: Int) throws {
        try database.write { db in
            guard let meeting = try MeetingRecord.fetchOne(db, key: meetingID),
                  let workspace = try WorkspaceRecord.fetchOne(db, key: meeting.workspaceId),
                  workspace.url == nil,
                  var summary = try TextContentAccess.summary(meetingId: meetingID, in: db),
                  let promoted = try SummaryVersionRecord.fetchOne(
                      db, key: ["meetingId": meetingID.databaseValue, "version": version.databaseValue]
                  )
            else { throw TextContentError.changed }
            guard !promoted.isCurrent else { return }
            // The marker moves first so the body triggers see the promoted version as current and add nothing.
            try db.execute(sql: "UPDATE summary_versions SET isCurrent = 0 WHERE meetingId = ? AND isCurrent", arguments: [meetingID])
            try db.execute(
                sql: "UPDATE summary_versions SET isCurrent = 1 WHERE meetingId = ? AND version = ?", arguments: [meetingID, version]
            )
            summary.title = promoted.title
            summary.document = promoted.document
            try summary.save(db)
            _ = try SummaryExportRecord.filter(Column("meetingId") == meetingID).deleteAll(db)
        }
    }

    package func resolveMeetingIdForCalendarEvent(
        _ event: CalendarEvent,
        workspaceId: UUID,
        observedAt: Date = .now
    ) throws -> UUID? {
        try database.write { db in
            try Self.resolveMeeting(event, workspaceId: workspaceId, observedAt: observedAt, in: db)
        }
    }

    package func resolveMeetingIdForCalendarEvent(
        _ event: CalendarEvent,
        workspaceId: UUID,
        observedAt: Date = .now
    ) async throws -> UUID? {
        try await database.write { db in
            try Self.resolveMeeting(event, workspaceId: workspaceId, observedAt: observedAt, in: db)
        }
    }

    private static func resolveMeeting(_ event: CalendarEvent, workspaceId: UUID, observedAt: Date, in db: Database) throws -> UUID? {
        guard let key = event.key else { return nil }
        let meetingId = try MeetingRecord
            .select(Column("id"))
            .filter(Column("workspace_id") == workspaceId)
            .filter(Column("calendar_event_ical_uid") == key.icalUid)
            .filter(Column("calendar_event_recurrence_id") == key.recurrenceId)
            .order(Column("createdAt").desc, Column("id").desc)
            .asRequest(of: UUID.self)
            .fetchOne(db)
        if meetingId != nil {
            try CalendarEventRecord.upsert(event: event, now: observedAt, in: db)
        }
        return meetingId
    }
}
