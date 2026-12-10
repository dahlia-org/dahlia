import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

extension SearchIndexStore {
    func reconcileProjectHierarchyChange(id: UUID, generation: Int) async throws {
        let affected = try await dbQueue.read { db -> ([ProjectRecord], [UUID: String]) in
            guard let project = try ProjectRecord.fetchOne(db, key: id) else { return ([], [:]) }
            let projects = try ProjectRecord.hierarchy(projectId: id, workspaceId: project.workspaceId, in: db)
            let paths = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0.path) })
            guard !paths.isEmpty else { return ([], [:]) }
            let projectIDs = Array(paths.keys)
            let placeholders = Array(repeating: "?", count: projectIDs.count).joined(separator: ",")
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT id, projectId FROM meetings WHERE projectId IN (\(placeholders))",
                arguments: StatementArguments(projectIDs)
            )
            let meetingPaths = Dictionary(uniqueKeysWithValues: rows.compactMap { row -> (UUID, String)? in
                let meetingID: UUID = row["id"]
                let meetingProjectID: UUID = row["projectId"]
                return paths[meetingProjectID].map { (meetingID, $0) }
            })
            return (projects, meetingPaths)
        }
        for project in affected.0 {
            try await indexProject(project, generation: generation)
        }
        for (meetingID, projectPath) in affected.1 {
            try await indexMeeting(id: meetingID, generation: generation, projectPath: projectPath)
        }
    }

    func indexScreenshot(id: UUID, generation: Int) async throws {
        try await dbQueue.write { db in
            try indexScreenshotDocument(id: id, generation: generation, in: db)
        }
    }

    package func storeScreenshotAnalyses(_ results: [ScreenshotAnalysis], generation: Int, job: SearchIndexJob? = nil) async throws {
        try await ScreenshotWriteStore(database: dbQueue).storeAnalyses(results, generation: generation, job: job)
    }

    func indexMeeting(
        id: UUID,
        generation: Int,
        projectPath knownProjectPath: String? = nil
    ) async throws {
        try await dbQueue.write { db in
            try indexMeetingDocument(id: id, generation: generation, projectPath: knownProjectPath, in: db)
        }
    }

    func indexProject(id: UUID, generation: Int) async throws {
        try await dbQueue.write { db in
            guard let project = try ProjectRecord.fetchResolved(id: id, in: db) else { return }
            try upsertDocument(
                Self.projectDocument(project),
                generation: generation,
                in: db
            )
        }
    }

    func indexProject(
        _ project: ProjectRecord,
        generation: Int
    ) async throws {
        try await dbQueue.write { db in
            try upsertDocument(
                Self.projectDocument(project),
                generation: generation,
                in: db
            )
        }
    }

    static func projectDocument(_ project: ProjectRecord) -> SearchDocumentProjection {
        SearchDocumentProjection(
            kind: "project",
            sourceID: project.id,
            workspaceID: project.workspaceId,
            meetingID: nil,
            projectID: project.id,
            fields: SearchDocumentFields(
                title: project.name,
                description: project.description,
                calendar: "",
                tags: "",
                projectPath: project.path
            )
        )
    }

    func removeDocumentsOlderThan(generation: Int) async throws {
        let ids = try await dbQueue.read { db in
            try Int64.fetchAll(
                db,
                sql: "SELECT id FROM search_documents WHERE indexGeneration < ?",
                arguments: [generation]
            )
        }
        try await deleteDocuments(rowIDs: ids)
    }

    func removeOrphanedFTSRows() async throws {
        let ids = try await dbQueue.read { db in
            try Int64.fetchAll(
                db,
                sql: """
                SELECT search_documents_fts.rowid FROM search_documents_fts
                LEFT JOIN search_documents ON search_documents.id = search_documents_fts.rowid
                WHERE search_documents.id IS NULL
                """
            )
        }
        for batch in ids.chunked(maximumCount: 50) {
            try await dbQueue.write { db in
                for id in batch {
                    try db.execute(sql: "DELETE FROM search_documents_fts WHERE rowid = ?", arguments: [id])
                }
            }
        }
    }

    func deleteDocuments(
        where condition: String,
        arguments: [UUID]
    ) async throws {
        let ids = try await dbQueue.read { db in
            try Int64.fetchAll(db, sql: "SELECT id FROM search_documents WHERE \(condition)", arguments: StatementArguments(arguments))
        }
        try await deleteDocuments(rowIDs: ids)
    }

    nonisolated static func deleteDocuments(
        where condition: String,
        arguments: StatementArguments,
        in db: Database
    ) throws {
        let ids = try Int64.fetchAll(
            db,
            sql: "SELECT id FROM search_documents WHERE \(condition)",
            arguments: arguments
        )
        try Self.deleteDocuments(rowIDs: ids, in: db)
    }

    func deleteDocuments(rowIDs: [Int64]) async throws {
        for batch in rowIDs.chunked(maximumCount: 50) {
            try await dbQueue.write { db in
                try Self.deleteDocuments(rowIDs: batch, in: db)
            }
        }
    }

    nonisolated static func deleteDocuments(rowIDs: [Int64], in db: Database) throws {
        let previousSecureDelete = try Int.fetchOne(db, sql: "PRAGMA secure_delete") ?? 0
        try db.execute(sql: "PRAGMA secure_delete = ON")
        defer { try? db.execute(sql: "PRAGMA secure_delete = \(previousSecureDelete)") }
        for id in rowIDs {
            try db.execute(sql: "DELETE FROM search_documents_fts WHERE rowid = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM search_documents WHERE id = ?", arguments: [id])
        }
    }

    func indexChat(id: UUID) async throws {
        try await dbQueue.write { try indexChatDocument(id: id, in: $0) }
    }

    func indexChatItem(id: UUID) async throws {
        try await dbQueue.write { try indexChatItemDocument(id: id, in: $0) }
    }

    package func screenshotInputs(
        _ jobs: [SearchIndexJob], settings: @escaping @Sendable (WorkspaceRecord) -> WorkspaceGenerationSettings.ImageAnalysis
    ) async throws -> [UUID: ScreenshotAnalysisInput] {
        try await dbQueue.read { db in
            var inputs: [UUID: ScreenshotAnalysisInput] = [:]
            for job in jobs {
                guard let screenshot = try MeetingScreenshotRecord.fetchOne(db, key: job.targetID),
                      let meeting = try MeetingRecord.fetchOne(db, key: screenshot.meetingId),
                      let workspace = try WorkspaceRecord.fetchOne(db, key: meeting.workspaceId)
                else { continue }
                let analysis = settings(workspace)
                guard analysis.enabled, let outputLanguage = job.outputLanguage,
                      screenshot.remoteReference == nil || screenshot.localReference != nil,
                      (try? TextContentAccess.requireComplete(entity: .file, id: screenshot.originalFileId, in: db)) != nil else { continue }
                inputs[job.targetID] = ScreenshotAnalysisInput(
                    id: screenshot.id,
                    imageData: screenshot.imageData,
                    mimeType: screenshot.mimeType,
                    outputLanguage: outputLanguage,
                    model: analysis.model,
                    fallbackModel: analysis.fallbackModel
                )
            }
            return inputs
        }
    }

    package func process(_ jobs: [SearchIndexJob]) async throws {
        let generation = try await currentGeneration()
        guard let job = jobs.first else { return }
        switch job.targetKind {
        case "workspaceCleanup":
            try await deleteDocuments(where: "workspace_id = ?", arguments: [job.targetID])
        case "chat":
            try await indexChat(id: job.targetID)
        case "chatItem":
            try await indexChatItem(id: job.targetID)
        case "meeting":
            try await indexMeeting(id: job.targetID, generation: generation)
        case "meetingCleanup":
            try await deleteDocuments(where: "meetingId = ?", arguments: [job.targetID])
        case "project":
            try await indexProject(id: job.targetID, generation: generation)
        case "projectHierarchy":
            try await reconcileProjectHierarchyChange(id: job.targetID, generation: generation)
        case "projectCleanup":
            try await deleteDocuments(
                where: "kind = 'project' AND projectId = ?",
                arguments: [job.targetID]
            )
        case "screenshot":
            try await indexScreenshot(id: job.targetID, generation: generation)
        case "screenshotCleanup":
            try await deleteDocuments(
                where: "kind = 'screenshot' AND sourceId = ?",
                arguments: [job.targetID]
            )
        default:
            throw SearchIndexError.unknownJob(job.targetKind)
        }
    }
}

private extension Array {
    func chunked(maximumCount: Int) -> [[Element]] {
        guard !isEmpty else { return [] }
        return stride(from: 0, to: count, by: maximumCount).map {
            Array(self[$0 ..< Swift.min($0 + maximumCount, count)])
        }
    }
}
