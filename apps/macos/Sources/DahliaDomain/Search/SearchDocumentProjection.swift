import CryptoKit
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct SearchDocumentProjection {
    package let kind: String
    package let sourceID: UUID
    package let workspaceID: UUID
    package let meetingID: UUID?
    package let projectID: UUID?
    package let fields: SearchDocumentFields

    package init(kind: String, sourceID: UUID, workspaceID: UUID, meetingID: UUID?, projectID: UUID?, fields: SearchDocumentFields) {
        self.kind = kind
        self.sourceID = sourceID
        self.workspaceID = workspaceID
        self.meetingID = meetingID
        self.projectID = projectID
        self.fields = fields
    }

}

package struct SearchDocumentFields {
    package let title: String
    package let description: String
    package let summary: String
    package let calendar: String
    package let tags: String
    package let projectPath: String
    package let ocr: String
    package let caption: String
    package let summaryDescription: String

    package init(
        title: String,
        description: String,
        summary: String = "",
        calendar: String,
        tags: String,
        projectPath: String,
        ocr: String = "",
        caption: String = "",
        summaryDescription: String = ""
    ) {
        self.title = title
        self.description = description
        self.summary = summary
        self.calendar = calendar
        self.tags = tags
        self.projectPath = projectPath
        self.ocr = ocr
        self.caption = caption
        self.summaryDescription = summaryDescription
    }

    package func vectorHash(for kind: String) -> String {
        let trim: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let content = switch kind {
        case "meeting":
            [trim(title), [summaryDescription, summary].map(trim).filter { !$0.isEmpty }.joined(separator: "\n")]
        case "project":
            [projectPath, trim(description)]
        default:
            [title, description, summary, calendar, tags, projectPath, ocr, caption, summaryDescription]
        }
        let serialized = content
            .map { "\($0.utf8.count):\($0)" }.joined()
        return SHA256.hash(data: Data(serialized.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

package func indexScreenshotDocument(id: UUID, generation: Int, in db: Database) throws {
    guard let row = try Row.fetchOne(
        db,
        sql: """
        SELECT meeting_images.id, meeting_images.meetingId, meeting_images.ocrText, meeting_images.caption,
               meetings.workspace_id, meetings.projectId
        FROM meeting_images
        JOIN meetings ON meetings.id = meeting_images.meetingId
        WHERE meeting_images.id = ? AND (meeting_images.ocrText IS NOT NULL OR meeting_images.caption IS NOT NULL)
        """,
        arguments: [id]
    ) else {
        try db.execute(
            sql: "DELETE FROM search_documents_fts WHERE rowid IN (SELECT id FROM search_documents WHERE kind = 'screenshot' AND sourceId = ?)",
            arguments: [id]
        )
        try db.execute(sql: "DELETE FROM search_documents WHERE kind = 'screenshot' AND sourceId = ?", arguments: [id])
        return
    }
    try upsertDocument(
        SearchDocumentProjection(
            kind: "screenshot",
            sourceID: row["id"],
            workspaceID: row["workspace_id"],
            meetingID: row["meetingId"],
            projectID: row["projectId"],
            fields: SearchDocumentFields(
                title: "",
                description: "",
                calendar: "",
                tags: "",
                projectPath: "",
                ocr: row["ocrText"] ?? "",
                caption: row["caption"] ?? ""
            )
        ),
        generation: generation,
        in: db
    )
}

package func upsertDocument(
    _ document: SearchDocumentProjection,
    generation: Int,
    in db: Database
) throws {
    let hash = document.fields.vectorHash(for: document.kind)
    if let existing = try Row.fetchOne(
        db,
        sql: """
        SELECT id, EXISTS(
            SELECT 1 FROM search_documents_fts WHERE rowid = search_documents.id
        ) AS hasFTS
        FROM search_documents WHERE kind = ? AND sourceId = ?
        """,
        arguments: [document.kind, document.sourceID]
    ) {
        let id: Int64 = existing["id"]
        let hasFTS: Bool = existing["hasFTS"]
        try updateRegistry(document, rowID: id, hash: hash, generation: generation, in: db)
        if hasFTS {
            try updateFTS(rowID: id, fields: document.fields, in: db)
        } else {
            try insertFTS(rowID: id, fields: document.fields, in: db)
        }
        return
    }
    try insertRegistry(document, hash: hash, generation: generation, in: db)
    try insertFTS(rowID: db.lastInsertedRowID, fields: document.fields, in: db)
}

private func updateRegistry(
    _ document: SearchDocumentProjection,
    rowID: Int64,
    hash: String,
    generation: Int,
    in db: Database
) throws {
    try db.execute(
        sql: """
        UPDATE search_documents SET workspace_id = ?, meetingId = ?, projectId = ?,
            sourceContentHash = ?, indexGeneration = ?, updatedAt = ?
        WHERE id = ?
        """,
        arguments: [
            document.workspaceID,
            document.meetingID,
            document.projectID,
            hash,
            generation,
            Date(),
            rowID,
        ]
    )
}

private func insertRegistry(
    _ document: SearchDocumentProjection,
    hash: String,
    generation: Int,
    in db: Database
) throws {
    try db.execute(
        sql: """
        INSERT INTO search_documents(
            kind, sourceId, workspace_id, meetingId, projectId,
            sourceContentHash, indexGeneration, updatedAt
        ) VALUES(?, ?, ?, ?, ?, ?, ?, ?)
        """,
        arguments: [
            document.kind,
            document.sourceID,
            document.workspaceID,
            document.meetingID,
            document.projectID,
            hash,
            generation,
            Date(),
        ]
    )
}

private func insertFTS(rowID: Int64, fields: SearchDocumentFields, in db: Database) throws {
    try db.execute(
        sql: """
        INSERT INTO search_documents_fts(
            rowid, title, description, summary, calendar, tags, projectPath, ocr, caption
        ) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
        """,
        arguments: [
            rowID,
            fields.title,
            fields.description,
            fields.summary,
            fields.calendar,
            fields.tags,
            fields.projectPath,
            fields.ocr,
            fields.caption,
        ]
    )
}

private func updateFTS(rowID: Int64, fields: SearchDocumentFields, in db: Database) throws {
    try db.execute(
        sql: """
        UPDATE search_documents_fts
        SET title = ?, description = ?, summary = ?, calendar = ?, tags = ?, projectPath = ?, ocr = ?, caption = ?
        WHERE rowid = ?
        """,
        arguments: [
            fields.title,
            fields.description,
            fields.summary,
            fields.calendar,
            fields.tags,
            fields.projectPath,
            fields.ocr,
            fields.caption,
            rowID,
        ]
    )
}

package func indexMeetingDocument(id: UUID, generation: Int, projectPath knownProjectPath: String? = nil, in db: Database) throws {
    guard let meeting = try MeetingRecord.fetchOne(db, key: id) else { return }
    let calendar = try Row.fetchOne(
        db,
        sql: """
        SELECT title, description FROM calendar_events
        WHERE ical_uid = ? AND recurrence_id = ?
        """,
        arguments: [meeting.calendarEventIcalUid, meeting.calendarEventRecurrenceId]
    )
    let tags = try String.fetchAll(
        db,
        sql: """
        SELECT tags.name FROM tags JOIN meeting_tags ON meeting_tags.tagId = tags.id
        WHERE meeting_tags.meetingId = ? ORDER BY tags.id
        """,
        arguments: [id]
    ).joined(separator: " ")
    let projectPath: String = if let knownProjectPath {
        knownProjectPath
    } else if let projectID = meeting.projectId {
        try ProjectRecord.fetchResolved(id: projectID, in: db)?.path ?? ""
    } else {
        ""
    }
    let calendarText = [calendar?["title"] as String?, calendar?["description"] as String?]
        .compactMap(\.self).joined(separator: " ")
    let summaryDocument = try TextContentAccess.cachedSummary(meetingId: id, in: db)
        .flatMap { try? $0.loadDocument() }
    let summaryText = summaryDocument?.searchableBodyText ?? ""
    let fields = SearchDocumentFields(
        title: meeting.name,
        description: meeting.description,
        summary: summaryText,
        calendar: calendarText,
        tags: tags,
        projectPath: projectPath,
        summaryDescription: summaryDocument?.description ?? ""
    )
    try db.execute(
        sql: "UPDATE search_documents SET projectId = ? WHERE meetingId = ? AND projectId IS NOT ?",
        arguments: [meeting.projectId, id, meeting.projectId]
    )
    let document = SearchDocumentProjection(
        kind: "meeting",
        sourceID: id,
        workspaceID: meeting.workspaceId,
        meetingID: id,
        projectID: meeting.projectId,
        fields: fields
    )
    try upsertDocument(document, generation: generation, in: db)
}
