import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension SearchQueryService {
    static func searchScreenshotPage(
        workspaceID: UUID,
        criteria: MeetingSearchCriteria,
        after cursor: ScreenshotSearchCursor? = nil,
        limit: Int,
        dbQueue: any WriteDatabase
    ) async throws -> ScreenshotSearchPage {
        try await dbQueue.read { db in
            guard !criteria.text.isEmpty else {
                return ScreenshotSearchPage(items: [], nextCursor: nil, replacesResults: false)
            }
            var query: String?
            if !criteria.text.isEmpty {
                let phase = try String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'")
                guard phase == "ready" else { throw MeetingSearchError.indexUnavailable }
                guard let expression = try fullTextQuery(criteria.text, in: db) else {
                    return ScreenshotSearchPage(items: [], nextCursor: nil, replacesResults: false)
                }
                query = "{ocr caption} : (\(expression))"
            }
            let revision = try Int.fetchOne(
                db,
                sql: "SELECT indexRevision FROM search_index_state WHERE indexKind = 'fts'"
            ) ?? 0
            let replacesResults = cursor.map { $0.indexRevision != revision } ?? false
            let offset = replacesResults ? 0 : cursor?.offset ?? 0
            let projects = try ProjectRecord.fetchResolvedAll(workspaceId: workspaceID, in: db)
            let includedProjectIDs = screenshotDescendantProjectIDs(
                selectedIDs: criteria.projectIDs,
                projects: projects
            )
            let filter = screenshotSearchFilter(criteria, includedProjectIDs: includedProjectIDs)
            var arguments: StatementArguments = [workspaceID]
            if let query { arguments += [query] }
            arguments += filter.arguments
            arguments += [limit + 1, offset]
            var rows = try Row.fetchAll(
                db,
                sql: """
                SELECT meeting_images.id, meeting_images.meetingId, meeting_images.capturedAt,
                       meeting_images.mimeType, meeting_images.contentHash, meeting_images.cropRect, meeting_images.ocrText, meeting_images.caption,
                       meetings.name AS meetingTitle, meetings.description AS meetingDescription
                FROM meeting_images
                JOIN meetings ON meetings.id = meeting_images.meetingId
                \(query == nil ? "" :
                    "JOIN search_documents ON search_documents.sourceId = meeting_images.id AND search_documents.kind = 'screenshot' JOIN search_documents_fts ON search_documents_fts.rowid = search_documents.id")
                WHERE meetings.workspace_id = ?
                  \(query == nil ? "" : "AND search_documents_fts MATCH ?")
                  \(filter.condition)
                ORDER BY \(query == nil ? "" : SearchFTS5Tokenizer.screenshotRankingSQL + ",") meeting_images.capturedAt DESC, meeting_images.id
                LIMIT ? OFFSET ?
                """,
                arguments: arguments
            )
            let hasMore = rows.count > limit
            if hasMore { rows.removeLast() }
            let items = rows.map { screenshotSearchResult(row: $0) }
            return ScreenshotSearchPage(
                items: items,
                nextCursor: hasMore ? ScreenshotSearchCursor(
                    indexRevision: revision,
                    offset: offset + items.count
                ) : nil,
                replacesResults: replacesResults
            )
        }
    }

    private static func screenshotSearchResult(row: Row) -> ScreenshotSearchResult {
        ScreenshotSearchResult(
            id: row["id"],
            meetingID: row["meetingId"],
            meetingTitle: row["meetingTitle"],
            meetingDescription: row["meetingDescription"],
            capturedAt: row["capturedAt"],
            mimeType: row["mimeType"],
            contentHash: row["contentHash"],
            cropRect: ScreenshotCropRect.decode(from: row["cropRect"]),
            snippet: String(
                [row["caption"] as String? ?? "", row["ocrText"] as String? ?? ""].filter { !$0.isEmpty }.joined(separator: " ").prefix(180)
            )
        )
    }

    private static func screenshotSearchFilter(
        _ criteria: MeetingSearchCriteria,
        includedProjectIDs: Set<UUID>
    ) -> (condition: String, arguments: StatementArguments) {
        var conditions: [String] = []
        var arguments: StatementArguments = []
        let dateSQL = "COALESCE(meetings.recordingStartedAt, meetings.createdAt)"
        if let startDate = criteria.startDate {
            conditions.append("\(dateSQL) >= ?")
            arguments += [startDate]
        }
        if let endDate = criteria.endDate {
            conditions.append("\(dateSQL) < ?")
            arguments += [endDate]
        }
        if !criteria.projectIDs.isEmpty {
            let placeholders = Array(repeating: "?", count: includedProjectIDs.count).joined(separator: ",")
            conditions.append("meetings.projectId IN (\(placeholders))")
            arguments += StatementArguments(includedProjectIDs.sorted { $0.uuidString < $1.uuidString })
        }
        if !criteria.tagIDs.isEmpty {
            let placeholders = Array(repeating: "?", count: criteria.tagIDs.count).joined(separator: ",")
            conditions.append("""
            EXISTS (SELECT 1 FROM meeting_tags
                    WHERE meeting_tags.meetingId = meetings.id
                      AND meeting_tags.tagId IN (\(placeholders)))
            """)
            arguments += StatementArguments(criteria.tagIDs.sorted())
        }
        return (conditions.map { "AND \($0)" }.joined(separator: "\n"), arguments)
    }

    private static func screenshotDescendantProjectIDs(
        selectedIDs: Set<UUID>,
        projects: [ProjectRecord]
    ) -> Set<UUID> {
        var result = selectedIDs
        var changed = !result.isEmpty
        while changed {
            changed = false
            for project in projects where project.parentProjectId.map(result.contains) == true {
                changed = result.insert(project.id).inserted || changed
            }
        }
        return result
    }
}
