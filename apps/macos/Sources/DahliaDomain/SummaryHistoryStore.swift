import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct SummaryHistoryStore: Sendable {
    private let database: any DatabaseWriter
    package init(database: any DatabaseWriter) { self.database = database }

    package struct Page: Decodable, Sendable {
        package let items: [SummaryVersion]
        package let nextCursor: String?
        /// The version marked as the current summary.
        package var currentVersion: Int?
    }

    package func page(meetingID: UUID, before: String? = nil) async throws -> Page {
        try await database.read { db in
            let rows = try Row.fetchAll(db, sql: """
            SELECT version, title, savedAt,
                CASE WHEN json_valid(document) THEN json_extract(document, '$.metadata') END AS metadata
            FROM summary_versions WHERE meetingId = ? AND version < ? ORDER BY version DESC LIMIT 21
            """, arguments: [meetingID, before.flatMap(Int.init) ?? Int.max])
            let items = try rows.prefix(20).map { row in
                let metadata: String? = row["metadata"]
                return try SummaryVersion(
                    version: row["version"], title: row["title"], savedAt: row["savedAt"],
                    metadata: metadata.map { try JSONDecoder().decode(SummaryMetadata.self, from: Data($0.utf8)) }
                )
            }
            let currentVersion = try Int.fetchOne(
                db, sql: "SELECT version FROM summary_versions WHERE meetingId = ? AND isCurrent", arguments: [meetingID]
            )
            return Page(
                items: items, nextCursor: rows.count > 20 ? items.last.map { String($0.version) } : nil, currentVersion: currentVersion
            )
        }
    }

    package func document(meetingID: UUID, version: Int) async throws -> SummaryDocument {
        let json = try await database.read { db in
            guard let record = try SummaryVersionRecord.fetchOne(
                db,
                key: ["meetingId": meetingID.databaseValue, "version": version.databaseValue]
            )
            else { throw URLError(.fileDoesNotExist) }
            return record.document
        }
        return try await Self.decode(json)
    }

    @concurrent
    package func promote(meetingID: UUID, version: Int) async throws {
        try Task.checkCancellation()
        try MeetingWriteStore(database: database).promoteSummary(meetingID: meetingID, version: version)
    }

    @concurrent
    private static func decode(_ json: String) async throws -> SummaryDocument {
        try SummaryDocument.decode(databaseJSON: json)
    }
}
