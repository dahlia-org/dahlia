import CryptoKit
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
import GRDBSQLite

public final class MeetingAccessStore: Sendable {
    static let maximumSearchQueryLength = 1024

    public static var defaultDatabaseURL: URL {
        DahliaApplicationSupport.currentDirectoryURL
            .appending(path: "dahlia.sqlite")
    }

    let projectStore: ProjectStore
    let readAccess: DatabaseReadAccess
    let writeAccess: DatabaseWriteAccess
    public let workspaceID: UUID
    public let allowsWrites: Bool
    let accountScope: MCPAccountScope?
    let screenshotCache: ScreenshotFileStore?
    let imageResolver: @Sendable (UUID, UUID, UUID) throws -> Data
    let textResolver: (@Sendable (UUID, TextBrokerRequest) throws -> Data)?

    public init(
        databaseURL: URL = MeetingAccessStore.defaultDatabaseURL,
        workspaceID: UUID,
        allowsWrites: Bool = false,
        accountScope: MCPAccountScope? = nil,
        screenshotCache: ScreenshotFileStore? = nil,
        imageResolver: (@Sendable (UUID, UUID, UUID) throws -> Data)? = nil,
        textResolver: (@Sendable (UUID, TextBrokerRequest) throws -> Data)? = nil
    ) throws {
        var configuration = Configuration()
        configuration.readonly = !allowsWrites
        configuration.busyMode = .timeout(5)
        configuration.prepareDatabase { db in
            try SearchFTS5Tokenizer.register(in: db)
        }
        let database = try DatabaseQueue(path: databaseURL.path, configuration: configuration)
        projectStore = ProjectStore(dbQueue: database)
        readAccess = DatabaseReadAccess(reader: database)
        writeAccess = DatabaseWriteAccess(writer: database)
        self.workspaceID = workspaceID
        self.allowsWrites = allowsWrites
        self.accountScope = accountScope
        let usesAppDatabase = databaseURL.standardizedFileURL == Self.defaultDatabaseURL.standardizedFileURL
        self.textResolver = textResolver ?? (usesAppDatabase ? { @Sendable workspaceId, request in
            try DahliaImageBrokerProtocol.requestImage(.init(workspaceId: workspaceId, text: request))
        } : nil)
        self.screenshotCache = screenshotCache ?? (usesAppDatabase ? try? ScreenshotFileStore(readOnly: true) : nil)
        self.imageResolver = imageResolver ?? { workspaceId, meetingId, screenshotId in
            guard usesAppDatabase else { throw MeetingAccessError.screenshotUnavailable }
            do {
                return try DahliaImageBrokerProtocol.requestImage(.init(workspaceId: workspaceId, meetingId: meetingId, screenshotId: screenshotId))
            } catch { throw MeetingAccessError.screenshotUnavailable }
        }
    }

    /// App-side broker reads use the same scoped SQL without recursively entering IPC.
    public init(database: any DatabaseWriter, workspaceID: UUID) {
        projectStore = ProjectStore(dbQueue: database)
        readAccess = DatabaseReadAccess(reader: database)
        writeAccess = DatabaseWriteAccess(writer: database)
        self.workspaceID = workspaceID
        allowsWrites = false
        accountScope = nil
        screenshotCache = nil
        imageResolver = { _, _, _ in throw MeetingAccessError.screenshotUnavailable }
        textResolver = nil
    }

    package func scoped(to workspaceID: UUID) -> MeetingAccessStore {
        MeetingAccessStore(copying: self, workspaceID: workspaceID)
    }

    private init(copying store: MeetingAccessStore, workspaceID: UUID) {
        projectStore = store.projectStore
        readAccess = store.readAccess
        writeAccess = store.writeAccess
        self.workspaceID = workspaceID
        allowsWrites = store.allowsWrites
        accountScope = store.accountScope
        screenshotCache = store.screenshotCache
        imageResolver = store.imageResolver
        textResolver = store.textResolver
    }

    public func scopedWorkspace() throws -> ScopedWorkspace {
        try readAccess.read(fetchWorkspace(in:))
    }

    public func meeting(id: UUID) throws -> MeetingDetail {
        do {
            let result = try cachedMeeting(id: id)
            touchText(entity: .summary, meetingId: id)
            return result
        } catch TextContentError.incomplete {
            guard let textResolver else { throw TextContentError.incomplete }
            return try JSONDecoder().decode(MeetingDetail.self, from: textResolver(workspaceID, .init(operation: .meeting, meetingId: id)))
        }
    }

    private func cachedMeeting(id: UUID) throws -> MeetingDetail {
        try readAccess.read { db in
            let workspace = try fetchWorkspace(in: db)
            guard let row = try meetingRow(id: id, in: db) else {
                throw MeetingAccessError.meetingNotFound
            }
            let document = try TextContentAccess.summary(meetingId: id, in: db)?.document
            let summary: String?
            let structuredSummary: JSONValue?
            do {
                if let document {
                    let decoded = try StoredSummaryDocumentMarkdownRenderer.decode(json: document)
                    summary = StoredSummaryDocumentMarkdownRenderer.render(decoded)
                    structuredSummary = try StoredSummaryDocumentMarkdownRenderer.toolJSONValue(decoded)
                } else {
                    summary = nil
                    structuredSummary = nil
                }
            } catch {
                throw MeetingAccessError.invalidSummaryDocument
            }
            let attendeesJSON: String? = row["attendeesJson"]
            return try MeetingDetail(
                workspace: workspace,
                meeting: Self.metadata(from: row),
                // Synced snapshots come from other clients; one malformed value must not hide the meeting.
                attendees: attendeesJSON.flatMap { try? Self.snakeCaseDecoder.decode([MeetingAttendee].self, from: Data($0.utf8)) },
                summary: summary,
                structuredSummary: structuredSummary,
                summaryVersion: document.map(Self.summaryDocumentVersion),
                textContent: TextContentAccess.availability(entity: .summary, id: id, in: db)
            )
        }
    }

    /// 保存済みドキュメント文字列そのものから導く版。`summaries` に revision 列がないため、
    /// これを `update_meeting_summary` の compare-and-swap に使う。
    /// 書き手が採番を忘れる余地がなく、マイグレーションも不要。
    static func summaryDocumentVersion(_ storedDocument: String) -> String {
        SHA256.hash(data: Data(storedDocument.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    func validateSchema(in db: Database) throws {
        let meetingColumns = try String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('meetings')")
        let summaryColumns = try Set(String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('summaries')"))
        let searchColumns = try Set(String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('search_documents_fts')"))
        let projectColumns = try Set(String.fetchAll(db, sql: "SELECT name FROM pragma_table_info('projects')"))
        let legacySummaryColumns: Set = ["summary", "googleFileId", "workspaceRelativePath"]
        guard meetingColumns.contains("description"),
              try db.tableExists("summary_bodies"),
              try db.tableExists("transcript_segment_bodies"),
              try db.tableExists("file_text_bodies"),
              !summaryColumns.contains("document"),
              searchColumns.isSuperset(of: ["summary", "ocr", "caption"]),
              summaryColumns.isDisjoint(with: legacySummaryColumns),
              projectColumns.isSuperset(of: ["parentProjectId", "name", "nameKey", "projectType", "revision"]),
              try Bool.fetchOne(
                  db,
                  sql: """
                  SELECT COUNT(*) = 3 FROM sqlite_master
                  WHERE type = 'table'
                    AND name IN ('search_documents', 'search_documents_fts', 'search_index_state')
                  """
              ) == true
        else {
            throw MeetingAccessError.databaseUpgradeRequired
        }
    }

    func fetchWorkspace(in db: Database) throws -> ScopedWorkspace {
        try validateSchema(in: db)
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT id, name FROM workspaces WHERE id = ?",
            arguments: [workspaceID]
        ) else {
            throw MeetingAccessError.workspaceNotFound
        }
        return ScopedWorkspace(id: row["id"], name: row["name"])
    }

    private func meetingRow(id: UUID, in db: Database) throws -> Row? {
        try Row.fetchOne(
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
                \(Self.attendeesSQL) AS attendeesJson,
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
            WHERE meetings.id = ? AND meetings.workspace_id = ?
            """,
            arguments: [workspaceID, workspaceID, id, workspaceID]
        )
    }

    static func metadata(from row: Row) -> MeetingMetadata {
        let tagString: String? = row["tags"]
        return MeetingMetadata(
            id: row["id"],
            name: row["name"],
            description: row["description"],
            project: row["project"],
            projectID: row["projectId"],
            icalUID: row["icalUid"],
            recurrenceID: row["recurrenceId"],
            calendarTitle: row["calendarTitle"],
            status: row["status"],
            isRecording: row["isRecording"] ?? false,
            durationSeconds: row["duration"],
            createdAt: row["createdAt"],
            hasSummary: row["hasSummary"],
            transcriptSegmentCount: row["transcriptSegmentCount"],
            tags: tagString?.split(separator: "\u{1F}").map(String.init) ?? []
        )
    }

    func escapedLikePattern(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}

struct ScreenshotPayload {
    let fileId: UUID
    let metadata: MeetingScreenshotMetadata
    let imageData: Data?
    let remoteReference: String?
}

struct QueryComponents {
    var predicates: [String]
    var arguments: StatementArguments

    mutating func appendSimpleSearch(pattern: String) {
        predicates.append("""
        (
            meetings.name LIKE ? ESCAPE '\\' COLLATE NOCASE
            OR meetings.description LIKE ? ESCAPE '\\' COLLATE NOCASE
            OR calendar_events.title LIKE ? ESCAPE '\\' COLLATE NOCASE
            OR EXISTS (
                SELECT 1 FROM meeting_tags
                JOIN tags ON tags.id = meeting_tags.tagId
                WHERE meeting_tags.meetingId = meetings.id
                  AND tags.name LIKE ? ESCAPE '\\' COLLATE NOCASE
            )
        )
        """)
        for _ in 0 ..< 4 {
            arguments += [pattern]
        }
    }

}

struct MeetingCursor: Codable {
    let workspaceID: UUID
    let scope: String
    let indexRevision: Int?
    let createdAt: Date
    let meetingID: UUID

    func encoded() -> String {
        AccessCursorCodec.encode(self)
    }

    static func decode(_ value: String, workspaceID: UUID, scope: String, indexRevision: Int?) throws -> Self {
        try AccessCursorCodec.decode(Self.self, from: value) { cursor in
            cursor.workspaceID == workspaceID && cursor.scope == scope && cursor.indexRevision == indexRevision
        }
    }
}

final class SearchDeadline {
    let deadline = ContinuousClock.now + .seconds(30)
    var hasExpired: Bool { ContinuousClock.now >= deadline }
}

struct TranscriptCursor: Codable {
    let workspaceID: UUID
    let meetingID: UUID
    let startedAt: Date
    let elapsedSeconds: Double
    let segmentID: UUID
    let fromElapsedSeconds: Double?
    let toElapsedSeconds: Double?
    var contentRevision: Int?

    func encoded() -> String {
        AccessCursorCodec.encode(self)
    }

    static func decode(
        _ value: String,
        workspaceID: UUID,
        meetingID: UUID,
        fromElapsedSeconds: Double?,
        toElapsedSeconds: Double?
    ) throws -> Self {
        try AccessCursorCodec.decode(Self.self, from: value) { cursor in
            cursor.workspaceID == workspaceID
                && cursor.meetingID == meetingID
                && cursor.fromElapsedSeconds == fromElapsedSeconds
                && cursor.toElapsedSeconds == toElapsedSeconds
        }
    }
}

struct ScreenshotTextCursor: Codable {
    let workspaceID: UUID
    let revision: Int
    let scope: String
    let offset: Int
    let capturedAt: Date?
    let elapsedSeconds: Double?
    let screenshotID: UUID?

    func encoded() -> String { AccessCursorCodec.encode(self) }

    static func decode(_ value: String, workspaceID: UUID, revision: Int, scope: String) throws -> Self {
        try AccessCursorCodec.decode(Self.self, from: value) {
            $0.workspaceID == workspaceID && $0.revision == revision && $0.scope == scope && $0.offset >= 0
        }
    }
}

struct ScreenshotTextCursorFilterScope: Codable {
    let query: String?
    let projectID: UUID?
    let meetingID: UUID?
    let fromElapsedSeconds: Double?
    let toElapsedSeconds: Double?
    let createdFrom: Date?
    let createdBefore: Date?
}
