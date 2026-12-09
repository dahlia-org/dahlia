import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

enum SummaryWriteLimits {
    static let documentBytes = 256 * 1024
    static let sections = 200
    static let blocksPerSection = 500
    /// アプリの生成経路と同じ既定タグ色。
    static let generatedTagColorHex = "#808080"
}

public extension MeetingAccessStore {
    /// 保存済みサマリーをドキュメント全体の置換で更新する。
    ///
    /// docs/spec/desktop/summary.md の「訂正と export」と
    /// docs/spec/desktop/local-mcp-and-projects.md の「Export directory」に従い、
    /// Workspace ロックを取り、完全に事前検証してから
    /// ファイルを書き、単一トランザクションでデータベースを更新し、失敗時はファイルを書き戻す。
    func updateMeetingSummary(
        meetingID: UUID,
        expectedDocumentVersion: String,
        document: SummaryDocument
    ) throws -> SummaryMutationResult {
        try requireWriteAccess()

        let workspaceURL = try readAccess.read(summaryWorkspaceURL(in:))
        return try withWorkspaceMutationLock(workspaceURL: workspaceURL) { () throws -> SummaryMutationResult in
            let plan = try readAccess.read { db in
                try makeSummaryUpdatePlan(
                    meetingID: meetingID,
                    expectedDocumentVersion: expectedDocumentVersion,
                    document: document,
                    workspaceURL: workspaceURL,
                    in: db
                )
            }

            switch plan {
            case let .unchanged(result):
                return result
            case let .apply(update):
                let result = try applySummaryUpdate(update)
                DahliaWorkspaceChangeNotification.post(workspaceID: workspaceID)
                DahliaMeetingCanvasChangeNotification.post(meetingID: meetingID)
                return result
            }
        }
    }
}

extension MeetingAccessStore {
    enum SummaryUpdatePlan {
        case unchanged(SummaryMutationResult)
        case apply(SummaryUpdate)
    }

    struct SummaryUpdate {
        let meetingID: UUID
        let expectedDocumentVersion: String
        let storedDocument: String
        let summaryTitle: String
        let meetingName: String
        let meetingDescription: String
        let tags: [String]
        /// 書き戻す Workspace の Markdown。書き出し記録がない、または到達できない場合は nil。
        let workspaceFile: WorkspaceFileWrite?
        let workspaceExport: SummaryMutationResult.WorkspaceExportOutcome

        func result(staleExports: [String]) -> SummaryMutationResult {
            SummaryMutationResult(
                meetingID: meetingID,
                summaryVersion: MeetingAccessStore.summaryDocumentVersion(storedDocument),
                title: summaryTitle,
                description: meetingDescription,
                changed: true,
                workspaceExport: workspaceExport,
                staleExports: staleExports
            )
        }
    }

    struct WorkspaceFileWrite {
        let fileURL: URL
        let relativePath: String
        let markdown: String
        let previousContents: Data
        let screenshots: [WorkspaceScreenshot]
    }

    struct WorkspaceScreenshot {
        let id: UUID
        let source: ScreenshotRemoteReference
        let cropRect: ScreenshotCropRect?
    }

    func summaryWorkspaceURL(in db: Database) throws -> URL? {
        _ = try fetchWorkspace(in: db)
        let path = try String.fetchOne(
            db,
            sql: "SELECT path FROM workspaces WHERE id = ?",
            arguments: [workspaceID]
        )
        return path.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    // MARK: - Prevalidation

    func makeSummaryUpdatePlan(
        meetingID: UUID,
        expectedDocumentVersion: String,
        document: SummaryDocument,
        workspaceURL: URL?,
        in db: Database
    ) throws -> SummaryUpdatePlan {
        guard try Bool.fetchOne(
            db,
            sql: "SELECT 1 FROM meetings WHERE id = ? AND workspace_id = ?",
            arguments: [meetingID, workspaceID]
        ) != nil else {
            throw MeetingAccessError.meetingNotFound
        }

        guard let summary = try TextContentAccess.summary(meetingId: meetingID, in: db) else {
            throw MeetingAccessError.summaryNotFound
        }
        let existingDocument = summary.document
        guard Self.summaryDocumentVersion(existingDocument) == expectedDocumentVersion else {
            throw MeetingAccessError.summaryVersionConflict
        }

        try validate(document)
        let storedDocument = try document.databaseJSONString()
        guard storedDocument.utf8.count <= SummaryWriteLimits.documentBytes else {
            throw MeetingAccessError.invalidSummaryUpdate(
                "The stored summary document must be at most \(SummaryWriteLimits.documentBytes) bytes."
            )
        }
        try validateScreenshotReferences(document, meetingID: meetingID, in: db)

        let existingTitle = summary.title
        let meetingName = SummaryGeneratedMetadata.normalizedTitle(document.title) ?? ""
        let meetingDescription = SummaryGeneratedMetadata.normalizedDescription(document.description) ?? ""

        let normalizedExistingDocument = try SummaryDocument.decode(databaseJSON: existingDocument).databaseJSONString()
        guard storedDocument != normalizedExistingDocument else {
            return try .unchanged(SummaryMutationResult(
                meetingID: meetingID,
                summaryVersion: expectedDocumentVersion,
                title: existingTitle,
                description: meetingDescription,
                changed: false,
                workspaceExport: .unchanged,
                staleExports: staleExports(meetingID: meetingID, in: db)
            ))
        }

        var document = document
        document.metadata = nil
        let editedDocument = try document.databaseJSONString()
        let createdAt = summary.createdAt
        let workspaceFile = try makeWorkspaceFileWrite(
            meetingID: meetingID,
            document: document,
            createdAt: createdAt,
            workspaceURL: workspaceURL,
            in: db
        )

        return .apply(SummaryUpdate(
            meetingID: meetingID,
            expectedDocumentVersion: expectedDocumentVersion,
            storedDocument: editedDocument,
            summaryTitle: meetingName,
            meetingName: meetingName,
            meetingDescription: meetingDescription,
            tags: document.tags.filter { !$0.isEmpty },
            workspaceFile: workspaceFile.write,
            workspaceExport: workspaceFile.outcome
        ))
    }

    private func validate(_ document: SummaryDocument) throws {
        guard document.schemaVersion == 3 else {
            throw MeetingAccessError.invalidSummaryUpdate("schema_version must be 3.")
        }
        guard StoredSummaryDocumentMarkdownRenderer.hasValidTranscriptReferences(document) else {
            throw MeetingAccessError.invalidSummaryUpdate("transcript_ref must match HH:MM:SS.")
        }
        guard document.sections.count <= SummaryWriteLimits.sections else {
            throw MeetingAccessError.invalidSummaryUpdate(
                "The summary must have at most \(SummaryWriteLimits.sections) sections."
            )
        }

        var sectionIDs: Set<UUID> = []
        var blockIDs: Set<UUID> = []
        for section in document.sections {
            guard sectionIDs.insert(section.id).inserted else {
                throw MeetingAccessError.invalidSummaryUpdate("Section ids must be unique within the summary.")
            }
            guard section.blocks.count <= SummaryWriteLimits.blocksPerSection else {
                throw MeetingAccessError.invalidSummaryUpdate(
                    "Each section must have at most \(SummaryWriteLimits.blocksPerSection) blocks."
                )
            }
            for block in section.blocks where !blockIDs.insert(block.id).inserted {
                throw MeetingAccessError.invalidSummaryUpdate("Block ids must be unique within the summary.")
            }
        }
    }

    private func validateScreenshotReferences(
        _ document: SummaryDocument,
        meetingID: UUID,
        in db: Database
    ) throws {
        let referenced = document.referencedScreenshotIds
        guard !referenced.isEmpty else { return }
        guard try referenced.isSubset(of: meetingScreenshotIDs(meetingID: meetingID, in: db)) else {
            throw MeetingAccessError.summaryScreenshotNotFound
        }
    }

    private func meetingScreenshotIDs(meetingID: UUID, in db: Database) throws -> Set<UUID> {
        let ids = try UUID.fetchAll(
            db,
            sql: """
            SELECT meeting_images.id
            FROM meeting_images
            JOIN meetings ON meetings.id = meeting_images.meetingId
            WHERE meeting_images.meetingId = ? AND meetings.workspace_id = ?
            """,
            arguments: [meetingID, workspaceID]
        )
        return Set(ids)
    }

    private func staleExports(meetingID: UUID, in db: Database) throws -> [String] {
        try String.fetchAll(
            db,
            sql: "SELECT type FROM summary_exports WHERE meetingId = ? AND type <> 'vault' ORDER BY type",
            arguments: [meetingID]
        )
    }

    // MARK: - Workspace markdown

    private func makeWorkspaceFileWrite(
        meetingID: UUID,
        document: SummaryDocument,
        createdAt: Date,
        workspaceURL: URL?,
        in db: Database
    ) throws -> (write: WorkspaceFileWrite?, outcome: SummaryMutationResult.WorkspaceExportOutcome) {
        guard let workspaceURL else { return (nil, .notExported) }
        guard let storedURL = try String.fetchOne(
            db,
            sql: "SELECT url FROM summary_exports WHERE meetingId = ? AND type = 'vault'",
            arguments: [meetingID]
        ), let relativePath = workspaceRelativeSummaryPath(storedURL) else {
            return (nil, .notExported)
        }

        guard let fileURL = WorkspaceSummaryFileLocator.findSummaryFile(
            storedRelativePath: relativePath,
            workspaceURL: workspaceURL
        ) else {
            return (nil, .fileMissing)
        }
        let reachable = try isInsideWorkspace(fileURL, workspaceURL: workspaceURL) && !containsSymbolicLink(fileURL, workspaceURL: workspaceURL)
        guard reachable else {
            return (nil, .fileMissing)
        }

        let screenshots = try workspaceScreenshots(
            for: document.referencedScreenshotIds,
            meetingID: meetingID,
            in: db
        )
        let rendered = ObsidianMarkdownSummaryRenderer.render(
            document: document,
            context: SummaryMarkdownRenderContext(
                meetingId: meetingID,
                createdAt: createdAt,
                screenshotURLs: Dictionary(uniqueKeysWithValues: screenshots.map { screenshot in
                    let variant: ScreenshotVariant = screenshot.cropRect == nil ? .original : .cropped
                    return (screenshot.id, screenshotDirectory.appending(path: screenshot.source.cacheKey(variant: variant)))
                })
            )
        )

        guard let previousContents = try? Data(contentsOf: fileURL) else {
            return (nil, .fileMissing)
        }
        let write = WorkspaceFileWrite(
            fileURL: fileURL,
            relativePath: relativePath,
            markdown: rendered.markdown,
            previousContents: previousContents,
            screenshots: screenshots
        )
        return (write, .updated)
    }

    /// 要約 Markdown が参照するアプリ管理下の画像。クロップ座標があれば切り抜き済みバリアント、なければ原本を使う。
    private func workspaceScreenshots(
        for screenshotIDs: Set<UUID>,
        meetingID: UUID,
        in db: Database
    ) throws -> [WorkspaceScreenshot] {
        guard !screenshotIDs.isEmpty else { return [] }
        let cropSelection = try MeetingScreenshotAccessSupport.cropRectSelection(in: db)
        let placeholders = Array(repeating: "?", count: screenshotIDs.count).joined(separator: ", ")
        var arguments: StatementArguments = [meetingID, workspaceID]
        arguments += StatementArguments(Array(screenshotIDs))
        let rows = try Row.fetchAll(
            db,
            sql: """
            SELECT meeting_images.id, meeting_images.fileId,
                   coalesce(meeting_images.localReference, meeting_images.remoteReference) AS reference,
                   \(cropSelection)
            FROM meeting_images
            JOIN meetings ON meetings.id = meeting_images.meetingId
            WHERE meeting_images.meetingId = ? AND meetings.workspace_id = ?
              AND meeting_images.id IN (\(placeholders))
            """,
            arguments: arguments
        )

        return rows.compactMap { row in
            guard let reference: String = row["reference"],
                  let source = try? JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(reference.utf8)),
                  source.fileId == row["fileId"] as UUID else { return nil }
            return WorkspaceScreenshot(id: row["id"], source: source, cropRect: ScreenshotCropRect.decode(from: row["cropRect"]))
        }
    }

    private func containsSymbolicLink(_ fileURL: URL, workspaceURL: URL) throws -> Bool {
        let root = workspaceURL.standardizedFileURL
        var current = root
        for component in fileURL.standardizedFileURL.pathComponents.dropFirst(root.pathComponents.count) {
            current.append(path: component)
            if try current.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
                return true
            }
        }
        return false
    }

    private var screenshotDirectory: URL {
        URL(filePath: readAccess.path).deletingLastPathComponent().appending(path: "FileStore")
    }

    /// ファイルを先に書き、データベース更新が失敗したら元の内容へ戻す。
    private func writingWorkspaceFile<T>(
        _ update: SummaryUpdate,
        operation: () throws -> T
    ) throws -> T {
        guard let file = update.workspaceFile else { return try operation() }

        let croppedScreenshots = file.screenshots.filter { $0.cropRect?.validated != nil }
        if !croppedScreenshots.isEmpty {
            let files = try ScreenshotFileStore(directory: screenshotDirectory)
            for screenshot in croppedScreenshots {
                _ = try ScreenshotContentProvider.readStoredContent(
                    variant: .original, cropRect: screenshot.cropRect, source: screenshot.source,
                    files: files, recordAccess: false
                )
            }
        }
        _ = try SummaryExportService.writeSummaryFile(fileURL: file.fileURL, markdown: file.markdown)
        do {
            return try operation()
        } catch {
            do {
                try file.previousContents.write(to: file.fileURL, options: .atomic)
            } catch {
                throw MeetingAccessError.workspaceRollbackFailed
            }
            throw error
        }
    }

    // MARK: - Database

    func applySummaryUpdate(_ update: SummaryUpdate) throws -> SummaryMutationResult {
        try writingWorkspaceFile(update) {
            try writeAccess.write { db in
                if accountScope != nil { _ = try fetchWorkspace(in: db) }
                let staleExports = try commitSummaryUpdate(update, in: db)
                return update.result(staleExports: staleExports)
            }
        }
    }

    func commitSummaryUpdate(_ update: SummaryUpdate, in db: Database) throws -> [String] {
        guard let currentDocument = try TextContentAccess.summary(meetingId: update.meetingID, in: db)?.document else {
            throw MeetingAccessError.summaryNotFound
        }
        guard Self.summaryDocumentVersion(currentDocument) == update.expectedDocumentVersion else {
            throw MeetingAccessError.summaryVersionConflict
        }

        let now = Date()
        try db.execute(
            sql: "UPDATE summary_bodies SET document = ? WHERE meetingId = ? AND document = ?",
            arguments: [update.storedDocument, update.meetingID, currentDocument]
        )
        guard db.changesCount == 1 else {
            throw MeetingAccessError.summaryVersionConflict
        }

        try db.execute(sql: "UPDATE summaries SET title = ? WHERE meetingId = ?", arguments: [update.summaryTitle, update.meetingID])

        try db.execute(
            sql: "UPDATE meetings SET name = ?, description = ?, updatedAt = ? WHERE id = ? AND workspace_id = ?",
            arguments: [update.meetingName, update.meetingDescription, now, update.meetingID, workspaceID]
        )

        try MeetingWriteStore.mergeGeneratedSummaryTags(update.tags, meetingId: update.meetingID, in: db)

        if let file = update.workspaceFile {
            try db.execute(
                sql: "UPDATE summary_exports SET url = ?, updatedAt = ? WHERE meetingId = ? AND type = 'vault'",
                arguments: [workspaceSummaryURL(file.relativePath), now, update.meetingID]
            )
        }
        return try staleExports(meetingID: update.meetingID, in: db)
    }

    // アプリの生成経路と同じく追加のみ。既存タグは外さない。

}
