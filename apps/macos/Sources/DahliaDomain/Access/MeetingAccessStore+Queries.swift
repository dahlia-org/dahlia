import CryptoKit
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
import GRDBSQLite

extension MeetingAccessStore {
    public func queryMeetings(_ query: MeetingQuery = MeetingQuery()) throws -> MeetingQueryPage {
        var result = try cachedQueryMeetings(query)
        if query.query?.isEmpty == false {
            result.searchScope = query.simple ? "device_metadata" : "device_metadata_and_retained_text_including_tags_calendar"
        }
        return result
    }

    private func cachedQueryMeetings(_ query: MeetingQuery) throws -> MeetingQueryPage {
        guard (1 ... 100).contains(query.limit) else {
            throw MeetingAccessError.invalidLimit(maximum: 100)
        }
        if let queryText = query.query, !queryText.dropFirst(Self.maximumSearchQueryLength).isEmpty {
            throw MeetingAccessError.invalidSearchQuery(maximum: Self.maximumSearchQueryLength)
        }

        return try readAccess.read { db in
            let workspace = try fetchWorkspace(in: db)
            let usesTextSearch = query.query?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            return try withSearchDeadline(enabled: usesTextSearch, in: db) {
                let usesFullTextSearch = usesTextSearch && !query.simple
                let indexRevision = try usesFullTextSearch ? fullTextIndexRevision(in: db) : nil
                let cursorScope = meetingCursorScope(query)
                let cursor = try query.cursor.map {
                    try MeetingCursor.decode($0, workspaceID: workspaceID, scope: cursorScope, indexRevision: indexRevision)
                }
                let queryComponents = try meetingQueryComponents(query, cursor: cursor, in: db)
                let rows = try meetingRows(in: db, components: queryComponents, limit: query.limit)
                let hasMore = rows.count > query.limit
                let pageRows = hasMore ? Array(rows.prefix(query.limit)) : rows
                let meetings = pageRows.map(Self.metadata(from:))
                let nextCursor = hasMore ? meetings.last.map {
                    MeetingCursor(
                        workspaceID: workspaceID,
                        scope: cursorScope,
                        indexRevision: indexRevision,
                        createdAt: $0.createdAt,
                        meetingID: $0.id
                    ).encoded()
                } : nil
                return MeetingQueryPage(workspace: workspace, meetings: meetings, nextCursor: nextCursor)
            }
        }
    }

    public func queryScreenshots(_ query: ScreenshotTextQuery) throws -> ScreenshotTextQueryPage {
        var result = try cachedQueryScreenshots(query)
        if query.query != nil { result.searchScope = "device_retained_text" }
        return result
    }

    private func cachedQueryScreenshots(_ query: ScreenshotTextQuery) throws -> ScreenshotTextQueryPage {
        let text = try validatedScreenshotQueryText(query)
        return try readAccess.read { db in
            let workspace = try fetchWorkspace(in: db)
            if let meetingID = query.meetingID, try !meetingExists(id: meetingID, in: db) {
                throw MeetingAccessError.meetingNotFound
            }
            return try withSearchDeadline(enabled: text != nil, in: db) {
                // A listing continues by capture position independently of full-text index rebuilds.
                let revision = try text == nil ? 0 : fullTextIndexRevision(in: db)
                let scope = screenshotCursorScope(text: text, query: query)
                let cursor = try query.cursor.map {
                    try ScreenshotTextCursor.decode($0, workspaceID: workspaceID, revision: revision, scope: scope)
                }
                let elapsedSQL = Self.elapsedSecondsSQL(timestampColumn: "meeting_images.capturedAt")
                var source = """
                FROM meeting_images
                JOIN meetings ON meetings.id = meeting_images.meetingId
                """
                var conditions = ["meetings.workspace_id = ?"]
                var arguments: StatementArguments = [workspaceID]
                var order = query.meetingID == nil
                    ? "meeting_images.capturedAt, meeting_images.id"
                    : "elapsedSeconds, meeting_images.id"
                var tokens: [String] = []
                if let text {
                    guard let fullTextQuery = try SearchQueryService.fullTextQuery(text, in: db) else {
                        return ScreenshotTextQueryPage(workspace: workspace, screenshots: [], nextCursor: nil)
                    }
                    tokens = try SearchFTS5Tokenizer.queryTokens(for: text, in: db)
                    source = """
                    FROM search_documents
                    JOIN search_documents_fts ON search_documents_fts.rowid = search_documents.id
                    JOIN meeting_images ON meeting_images.id = search_documents.sourceId
                    JOIN meetings ON meetings.id = meeting_images.meetingId
                    """
                    conditions += ["search_documents.kind = 'screenshot'", "search_documents.workspace_id = ?", "search_documents_fts MATCH ?"]
                    arguments += [workspaceID, "{ocr caption} : (\(fullTextQuery))"]
                    order = "\(SearchFTS5Tokenizer.screenshotRankingSQL), meeting_images.capturedAt DESC, meeting_images.id"
                }
                Self.appendScreenshotFilters(query, elapsedSQL: elapsedSQL, conditions: &conditions, arguments: &arguments)
                if text == nil, let cursor {
                    let position = try screenshotPositionCondition(query, cursor: cursor, elapsedSQL: elapsedSQL)
                    conditions.append(position.0)
                    arguments += position.1
                }
                arguments += [query.limit + 1, text == nil ? 0 : cursor?.offset ?? 0]
                let referenceSelection = try MeetingScreenshotAccessSupport.referenceSelection(in: db)
                let cropSelection = try MeetingScreenshotAccessSupport.cropRectSelection(in: db)
                var rows = try Row.fetchAll(
                    db,
                    sql: Self.screenshotSelectSQL(
                        source: source,
                        conditions: conditions,
                        order: order,
                        referenceSelection: referenceSelection,
                        cropSelection: cropSelection,
                        elapsedSQL: elapsedSQL
                    ),
                    arguments: arguments
                )
                let hasMore = rows.count > query.limit
                if hasMore { rows.removeLast() }
                let screenshots = screenshotMetadata(rows, matching: tokens)
                let last = text == nil ? screenshots.last : nil
                let nextCursor = hasMore
                    ? ScreenshotTextCursor(
                        workspaceID: workspaceID,
                        revision: revision,
                        scope: scope,
                        offset: text == nil ? 0 : (cursor?.offset ?? 0) + screenshots.count,
                        capturedAt: last?.capturedAt,
                        elapsedSeconds: last?.elapsedSeconds,
                        screenshotID: last?.id
                    ).encoded()
                    : nil
                return ScreenshotTextQueryPage(workspace: workspace, screenshots: screenshots, nextCursor: nextCursor)
            }
        }
    }

    private func fullTextIndexRevision(in db: Database) throws -> Int {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT phase, indexRevision FROM search_index_state WHERE indexKind = 'fts'"
        ) else {
            throw MeetingAccessError.searchUnavailable
        }
        let phase: String = row["phase"]
        guard phase == "ready" else { throw MeetingAccessError.searchUnavailable }
        return row["indexRevision"]
    }

    private func withSearchDeadline<Result>(
        enabled: Bool,
        in db: Database,
        _ operation: () throws -> Result
    ) throws -> Result {
        guard enabled else { return try operation() }
        let deadline = SearchDeadline()
        sqlite3_progress_handler(
            db.sqliteConnection,
            1000,
            { context in
                guard let context else { return 0 }
                let deadline = Unmanaged<SearchDeadline>.fromOpaque(context).takeUnretainedValue()
                return deadline.hasExpired ? 1 : 0
            },
            Unmanaged.passUnretained(deadline).toOpaque()
        )
        defer { sqlite3_progress_handler(db.sqliteConnection, 0, nil, nil) }
        do {
            return try withExtendedLifetime(deadline, operation)
        } catch DatabaseError.SQLITE_INTERRUPT {
            throw MeetingAccessError.searchTimedOut
        }
    }

    /// The synchronized snapshot wins over this Mac's calendar row, so a meeting synced from another device keeps its attendees.
    static let attendeesSQL = """
    CASE WHEN meetings.calendarSyncMetadata IS NOT NULL
         THEN json_extract(CAST(meetings.calendarSyncMetadata AS TEXT), '$.calendarEvent.attendees')
         ELSE calendar_events.attendees_json END
    """

    static let snakeCaseDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    private func meetingQueryComponents(_ query: MeetingQuery, cursor: MeetingCursor?, in db: Database) throws -> QueryComponents {
        var components = QueryComponents(predicates: ["meetings.workspace_id = ?"], arguments: [workspaceID])
        let trimmedQuery = query.query?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedQuery, !trimmedQuery.isEmpty {
            if query.simple {
                components.appendSimpleSearch(pattern: "%\(escapedLikePattern(trimmedQuery))%")
            } else {
                let tokens = try SearchFTS5Tokenizer.queryTokens(for: trimmedQuery, in: db)
                let ordered = try SearchQueryService.orderedQueryTokens(tokens, in: db)
                let candidates = SearchQueryService.meetingCandidates(queryTokens: ordered, workspaceID: workspaceID)
                components.predicates.append("meetings.id IN (\(candidates.sql))")
                components.arguments += candidates.arguments
            }
        }
        let trimmedProject = query.project?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedProject, !trimmedProject.isEmpty {
            components.predicates.append("projects.name = ? COLLATE NOCASE")
            components.arguments += [trimmedProject]
        }
        if let projectID = query.projectID {
            components.predicates.append("projects.id = ?")
            components.arguments += [projectID]
        }
        let trimmedIcalUID = query.icalUID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedIcalUID, !trimmedIcalUID.isEmpty {
            components.predicates.append("meetings.calendar_event_ical_uid = ?")
            components.arguments += [trimmedIcalUID]
        }
        let trimmedAttendee = query.attendee?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedAttendee, !trimmedAttendee.isEmpty {
            db.add(function: DatabaseFunction("dahlia_attendee_contains", argumentCount: 2, pure: true) { values in
                guard let text = String.fromDatabaseValue(values[0]),
                      let query = String.fromDatabaseValue(values[1]) else { return false }
                return text.range(of: query, options: .caseInsensitive) != nil
            })
            components.predicates.append("""
            EXISTS (
                SELECT 1 FROM json_each(\(Self.attendeesSQL)) AS attendee
                WHERE dahlia_attendee_contains(attendee.value ->> 'email', ?)
                   OR dahlia_attendee_contains(attendee.value ->> 'display_name', ?)
            )
            """)
            components.arguments += [trimmedAttendee, trimmedAttendee]
        }
        if let createdFrom = query.createdFrom {
            components.predicates.append("meetings.createdAt >= ?")
            components.arguments += [createdFrom]
        }
        if let createdBefore = query.createdBefore {
            components.predicates.append("meetings.createdAt < ?")
            components.arguments += [createdBefore]
        }
        if let cursor {
            components.predicates.append("(meetings.createdAt < ? OR (meetings.createdAt = ? AND meetings.id < ?))")
            components.arguments += [cursor.createdAt, cursor.createdAt, cursor.meetingID]
        }
        return components
    }

    private func meetingCursorScope(_ query: MeetingQuery) -> String {
        let components = MeetingCursorFilterScope(
            query: query.query?.trimmingCharacters(in: .whitespacesAndNewlines),
            simple: query.simple,
            project: query.project?.trimmingCharacters(in: .whitespacesAndNewlines),
            projectID: query.projectID,
            icalUID: query.icalUID?.trimmingCharacters(in: .whitespacesAndNewlines),
            attendee: query.attendee?.trimmingCharacters(in: .whitespacesAndNewlines),
            createdFrom: query.createdFrom,
            createdBefore: query.createdBefore
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(components) else { return "meetings" }
        return data.base64EncodedString()
    }

    private func screenshotCursorScope(text: String?, query: ScreenshotTextQuery) -> String {
        let components = ScreenshotTextCursorFilterScope(
            query: text,
            projectID: query.projectID,
            meetingID: query.meetingID,
            fromElapsedSeconds: query.fromElapsedSeconds,
            toElapsedSeconds: query.toElapsedSeconds,
            createdFrom: query.createdFrom,
            createdBefore: query.createdBefore
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(components) else { return "screenshots" }
        return data.base64EncodedString()
    }

    func transcriptCountSQL(in _: Database) throws -> String {
        "(SELECT COUNT(*) FROM transcript_segments WHERE transcript_segments.meetingId = meetings.id)"
    }

    private func meetingRows(in db: Database, components: QueryComponents, limit: Int) throws -> [Row] {
        var arguments: StatementArguments = [workspaceID, workspaceID]
        arguments += components.arguments
        arguments += [limit + 1]
        return try Row.fetchAll(
            db,
            sql: """
            WITH RECURSIVE project_paths(id, workspace_id, name) AS (
                SELECT id, workspace_id, name
                FROM projects
                WHERE parentProjectId IS NULL AND workspace_id = ?
                UNION ALL
                SELECT child.id, child.workspace_id, project_paths.name || '/' || child.name
                FROM projects AS child
                JOIN project_paths ON project_paths.id = child.parentProjectId
                WHERE child.workspace_id = ?
            )
            SELECT
                meetings.id,
                meetings.name,
                meetings.description,
                projects.name AS project,
                projects.id AS projectId,
                meetings.calendar_event_ical_uid AS icalUid,
                meetings.calendar_event_recurrence_id AS recurrenceId,
                calendar_events.title AS calendarTitle,
                meetings.status,
                EXISTS(SELECT 1 FROM recording_sessions rs WHERE rs.meetingId = meetings.id AND rs.endedAt IS NULL) AS isRecording,
                meetings.duration,
                meetings.createdAt,
                summaries.meetingId IS NOT NULL AS hasSummary,
                \(transcriptCountSQL(in: db)) AS transcriptSegmentCount,
                (SELECT GROUP_CONCAT(tags.name, char(31))
                 FROM meeting_tags JOIN tags ON tags.id = meeting_tags.tagId
                 WHERE meeting_tags.meetingId = meetings.id) AS tags
            FROM meetings
            LEFT JOIN project_paths AS projects
              ON projects.id = meetings.projectId
             AND projects.workspace_id = meetings.workspace_id
            LEFT JOIN calendar_events
              ON calendar_events.ical_uid = meetings.calendar_event_ical_uid
             AND calendar_events.recurrence_id = meetings.calendar_event_recurrence_id
            LEFT JOIN summaries ON summaries.meetingId = meetings.id
            WHERE \(components.predicates.joined(separator: " AND "))
            ORDER BY meetings.createdAt DESC, meetings.id DESC
            LIMIT ?
            """,
            arguments: arguments
        )
    }

    private static func appendScreenshotFilters(
        _ query: ScreenshotTextQuery, elapsedSQL: String, conditions: inout [String], arguments: inout StatementArguments
    ) {
        if let projectID = query.projectID {
            conditions.append("meetings.projectId = ?")
            arguments += [projectID]
        }
        if let meetingID = query.meetingID {
            conditions.append("meeting_images.meetingId = ?")
            arguments += [meetingID]
        }
        if let from = query.fromElapsedSeconds {
            conditions.append("\(elapsedSQL) >= ?")
            arguments += [from]
        }
        if let to = query.toElapsedSeconds {
            conditions.append("\(elapsedSQL) < ?")
            arguments += [to]
        }
        if let createdFrom = query.createdFrom {
            conditions.append("meeting_images.capturedAt >= ?")
            arguments += [createdFrom]
        }
        if let createdBefore = query.createdBefore {
            conditions.append("meeting_images.capturedAt < ?")
            arguments += [createdBefore]
        }
    }

    private func screenshotMetadata(_ rows: [Row], matching tokens: [String]) -> [ScreenshotTextMetadata] {
        rows.map { row in
            let elapsed: Double = row["elapsedSeconds"]
            return ScreenshotTextMetadata(
                id: row["id"],
                meetingID: row["meetingId"],
                meetingName: row["meetingName"],
                capturedAt: row["capturedAt"],
                elapsedSeconds: elapsed,
                timestamp: Self.timestamp(elapsedSeconds: elapsed),
                mimeType: row["mimeType"],
                // Without query tokens this is the leading excerpt of the same length.
                detectedText: (row["detectedText"] as String?).map { SearchFTS5Tokenizer.snippet($0, matching: tokens) },
                caption: row["caption"],
                filePath: originalFilePath(reference: row["remoteReference"], fileId: row["fileId"]),
                cropRect: ScreenshotCropRect.decode(from: row["cropRect"])
            )
        }
    }

    private func validatedScreenshotQueryText(_ query: ScreenshotTextQuery) throws -> String? {
        guard (1 ... 100).contains(query.limit) else {
            throw MeetingAccessError.invalidLimit(maximum: 100)
        }
        let text = query.query?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let text {
            guard text.count >= 2 else {
                throw MeetingAccessError.searchQueryTooShort(minimum: 2)
            }
            guard text.count <= Self.maximumSearchQueryLength else {
                throw MeetingAccessError.invalidSearchQuery(maximum: Self.maximumSearchQueryLength)
            }
        }
        try validateTimeRange(from: query.fromElapsedSeconds, to: query.toElapsedSeconds)
        return text
    }

    private func screenshotPositionCondition(
        _ query: ScreenshotTextQuery, cursor: ScreenshotTextCursor, elapsedSQL: String
    ) throws -> (String, StatementArguments) {
        guard let id = cursor.screenshotID, let capturedAt = cursor.capturedAt,
              let elapsed = cursor.elapsedSeconds else { throw MeetingAccessError.invalidCursor }
        if query.meetingID != nil {
            return ("(\(elapsedSQL), meeting_images.id) > (?, ?)", [elapsed, id])
        } else {
            return ("(meeting_images.capturedAt, meeting_images.id) > (?, ?)", [capturedAt, id])
        }
    }

    private static func screenshotSelectSQL(
        source: String,
        conditions: [String],
        order: String,
        referenceSelection: String,
        cropSelection: String,
        elapsedSQL: String
    ) -> String {
        """
        SELECT meeting_images.id, meeting_images.meetingId, meetings.name AS meetingName,
               meeting_images.capturedAt, meeting_images.mimeType,
               meeting_images.ocrText AS detectedText, meeting_images.caption,
               meeting_images.fileId, \(referenceSelection), \(cropSelection), \(elapsedSQL) AS elapsedSeconds
        \(source)
        LEFT JOIN recording_sessions AS sessions
          ON sessions.id = meeting_images.sessionId
         AND sessions.meetingId = meeting_images.meetingId
        WHERE \(conditions.joined(separator: " AND "))
        ORDER BY \(order)
        LIMIT ? OFFSET ?
        """
    }

}
