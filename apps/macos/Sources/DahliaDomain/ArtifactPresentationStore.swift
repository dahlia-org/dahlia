import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Workspace artifact projections and user deletion, shared by the catalog and standalone windows.
package struct ArtifactPresentationStore: Sendable {
    private let database: any DatabaseWriter
    package init(database: any DatabaseWriter) { self.database = database }

    package struct Item: Equatable, Identifiable, Sendable {
        package let id: UUID
        package let title: String
        package let pageCount: Int
        package let updatedAt: Date
    }

    package func listChanges(workspaceID: UUID, meetingID: UUID?) -> AsyncThrowingStream<Void, any Error> {
        databaseProjection(in: database, observation: ValueObservation.tracking(
            region: ArtifactRecord.filter(Column("workspace_id") == workspaceID),
            MeetingArtifactRecord.filter(Column("meetingId") == meetingID),
            fetch: { _ in () }
        ))
    }

    package func deckChanges(artifactID: UUID) -> AsyncThrowingStream<Void, any Error> {
        databaseProjection(in: database, observation: ValueObservation.tracking(
            region: ArtifactRecord.filter(key: artifactID), ArtifactPageRecord.filter(Column("artifactId") == artifactID),
            fetch: { _ in () }
        ))
    }

    package func list(workspaceID: UUID, meetingID: UUID?) async throws -> [Item] {
        try await database.read { db in
            try Row.fetchAll(db, sql: """
            SELECT a.id, a.title, a.updatedAt, (SELECT COUNT(*) FROM artifact_pages p WHERE p.artifactId = a.id) AS pageCount
            FROM artifacts a WHERE a.workspace_id = ? AND a.kind = 'slides'
                AND (? IS NULL OR EXISTS(SELECT 1 FROM meeting_artifacts m WHERE m.artifactId = a.id AND m.meetingId = ?))
            ORDER BY a.updatedAt DESC, a.id DESC
            """, arguments: [workspaceID, meetingID, meetingID]).map {
                Item(id: $0["id"], title: $0["title"], pageCount: $0["pageCount"], updatedAt: $0["updatedAt"])
            }
        }
    }

    package func deck(artifactID: UUID) async throws -> SlidesDeck? {
        try await database.read { db in
            guard let artifact = try ArtifactRecord.fetchOne(db, key: artifactID) else { return nil }
            let decoder = JSONDecoder()
            let header = try decoder.decode(JSONValue.self, from: Data(artifact.header.utf8))
            let pages = try ArtifactPageRecord.filter(Column("artifactId") == artifactID)
                .order(Column("position"), Column("id")).fetchAll(db)
                .map { try SlidesDeck.Page(id: $0.id, revision: $0.revision, body: decoder.decode(JSONValue.self, from: Data($0.body.utf8))) }
            return SlidesDeck(title: artifact.title, header: header, pages: pages)
        }
    }

    package func delete(_ id: UUID) async throws {
        _ = try await database.write { try ArtifactRecord.deleteOne($0, key: id) }
    }
}
