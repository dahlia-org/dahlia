import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// 要約関連ファイルを Workspace に書き出すサービス。
package enum WorkspaceSummaryExportService {
    package struct LockedSummaryExportRequest: Sendable {
        package let workspaceURL: URL
        package let workspaceID: UUID
        package let meetingID: UUID
        package let dbQueue: any WriteDatabase
        package let document: SummaryDocument
        package let summaryFileName: String
        package var isAlreadyPersisted = false
        package var previousWorkspaceRelativePath: String?
        package var previousWorkspaceID: UUID?

        package init(
            workspaceURL: URL,
            workspaceID: UUID,
            meetingID: UUID,
            dbQueue: any WriteDatabase,
            document: SummaryDocument,
            summaryFileName: String,
            isAlreadyPersisted: Bool = false,
            previousWorkspaceRelativePath: String? = nil,
            previousWorkspaceID: UUID? = nil
        ) {
            self.workspaceURL = workspaceURL
            self.workspaceID = workspaceID
            self.meetingID = meetingID
            self.dbQueue = dbQueue
            self.document = document
            self.summaryFileName = summaryFileName
            self.isAlreadyPersisted = isAlreadyPersisted
            self.previousWorkspaceRelativePath = previousWorkspaceRelativePath
            self.previousWorkspaceID = previousWorkspaceID
        }
    }

    package struct LockedSummaryExportResult: Sendable {
        package let fileURL: URL
        package let projectName: String

        package init(fileURL: URL, projectName: String) {
            self.fileURL = fileURL
            self.projectName = projectName
        }
    }

    package typealias TranscriptExporter = @Sendable (URL, UUID, String, Date, [TranscriptSegment], [RecordingSessionTimeline]) throws -> String
    package typealias SummaryWriter = @Sendable (URL, String) throws -> URL

    // The public export boundary mirrors the complete summary bundle payload.

    package static func exportSummaryBundle(
        projectURL: URL?,
        workspaceURL: URL,
        storedSummaryRelativePath: String? = nil,
        meetingId: UUID,
        createdAt: Date,
        projectName: String,
        segments: [TranscriptSegment],
        recordingSessions: [RecordingSessionTimeline] = [],
        summaryFileName: String,
        summaryMarkdown: String
    ) async throws -> URL {
        try await exportSummaryBundle(
            projectURL: projectURL,
            workspaceURL: workspaceURL,
            storedSummaryRelativePath: storedSummaryRelativePath,
            meetingId: meetingId,
            createdAt: createdAt,
            projectName: projectName,
            segments: segments,
            recordingSessions: recordingSessions,
            summaryFileName: summaryFileName,
            summaryMarkdown: summaryMarkdown,
            exportTranscript: TranscriptExportService.exportTranscript,
            writeSummary: writeSummaryFile
        )
    }

    // Test seams add exporter closures to the same complete payload.
    // swiftlint:disable:next function_parameter_count
    package static func exportSummaryBundle(
        projectURL: URL?,
        workspaceURL: URL,
        storedSummaryRelativePath: String? = nil,
        meetingId: UUID,
        createdAt: Date,
        projectName: String,
        segments: [TranscriptSegment],
        recordingSessions: [RecordingSessionTimeline] = [],
        summaryFileName: String,
        summaryMarkdown: String,
        exportTranscript: @escaping TranscriptExporter,
        writeSummary: @escaping SummaryWriter
    ) async throws -> URL {
        let summaryFileURL = try resolveSummaryFileURL(
            projectURL: projectURL,
            workspaceURL: workspaceURL,
            storedSummaryRelativePath: storedSummaryRelativePath,
            meetingId: meetingId,
            summaryFileName: summaryFileName
        )

        return try await withThrowingTaskGroup(of: URL?.self) { group in
            group.addTask {
                try writeSummary(summaryFileURL, summaryMarkdown)
            }
            group.addTask {
                _ = try exportTranscript(workspaceURL, meetingId, projectName, createdAt, segments, recordingSessions)
                return nil
            }

            var exportedSummaryURL: URL?
            for try await url in group {
                if let url {
                    exportedSummaryURL = url
                }
            }

            return exportedSummaryURL ?? summaryFileURL
        }
    }

    package static func exportSupportingArtifacts(
        workspaceURL: URL,
        meetingId: UUID,
        projectName: String,
        createdAt: Date,
        segments: [TranscriptSegment],
        recordingSessions: [RecordingSessionTimeline],
        screenshots: [MeetingScreenshotRecord],
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider(),
        dbQueue: (any WriteDatabase)? = nil
    ) async throws {
        try await exportSupportingArtifacts(
            workspaceURL: workspaceURL,
            meetingId: meetingId,
            projectName: projectName,
            createdAt: createdAt,
            segments: segments,
            recordingSessions: recordingSessions,
            screenshots: screenshots, contentProvider: contentProvider, dbQueue: dbQueue,
            exportTranscript: TranscriptExportService.exportTranscript
        )
    }

    // Test seams add exporter closures to the same supporting-artifact payload.

    package static func exportSupportingArtifacts(
        workspaceURL: URL,
        meetingId: UUID,
        projectName: String,
        createdAt: Date,
        segments: [TranscriptSegment],
        recordingSessions: [RecordingSessionTimeline],
        screenshots: [MeetingScreenshotRecord],
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider(),
        dbQueue: (any WriteDatabase)? = nil,
        exportTranscript: @escaping TranscriptExporter
    ) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                _ = try exportTranscript(
                    workspaceURL,
                    meetingId,
                    projectName,
                    createdAt,
                    segments,
                    recordingSessions
                )
            }
            let remoteScreenshots = screenshots.filter { $0.remoteReference != nil }
            if !remoteScreenshots.isEmpty {
                group.addTask {
                    for screenshot in remoteScreenshots {
                        _ = try await contentProvider.content(id: screenshot.id, dbQueue: dbQueue)
                    }
                }
            }
            try await group.waitForAll()
        }
    }

    package static func exportSummary(
        _ request: LockedSummaryExportRequest,
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider()
    ) async throws -> LockedSummaryExportResult? {
        // Generation may predate a crop edit; prepare images and render links from the same current snapshot.
        let screenshots = try await request.dbQueue.read { try referencedScreenshots(for: request, in: $0) }
        let screenshotDirectory: URL? = if screenshots.isEmpty {
            nil
        } else {
            try await contentProvider.fileStore(for: request.dbQueue).directory
        }
        for screenshot in screenshots where screenshot.cropRect?.validated != nil {
            try Task.checkCancellation()
            _ = try await contentProvider.content(id: screenshot.id, dbQueue: request.dbQueue)
        }
        try Task.checkCancellation()
        return try await withWorkspaceMutationLock(
            workspaceURL: request.workspaceURL,
            workspaceID: request.workspaceID
        ) {
            let latest = try request.dbQueue.read { db in
                let meeting = try MeetingRecord.fetchOne(db, key: request.meetingID)
                let project = try meeting?.projectId.flatMap {
                    try ProjectRecord.fetchResolved(id: $0, in: db)
                }
                let storedPath = try SummaryExportRecord.fetchOne(
                    meetingId: request.meetingID,
                    type: .workspace,
                    in: db
                )?.workspaceRelativePath
                let currentScreenshots = try referencedScreenshots(for: request, in: db)
                guard screenshots.count == currentScreenshots.count,
                      zip(screenshots, currentScreenshots).allSatisfy({ prepared, current in
                          prepared.id == current.id && prepared.originalFileId == current.originalFileId
                              && prepared.contentHash == current.contentHash && prepared.cropRect == current.cropRect
                              && prepared.localReference == current.localReference && prepared.remoteReference == current.remoteReference
                      }) else { throw TextContentError.changed }
                return (meeting, project, storedPath)
            }
            guard let meeting = latest.0,
                  meeting.workspaceId == request.workspaceID else {
                return nil
            }

            let repository = MeetingWriteStore(database: request.dbQueue)
            if request.isAlreadyPersisted {
                guard try request.dbQueue.read({ db in
                    try SummaryBodyRecord.fetchOne(db, key: request.meetingID)?.document == request.document.databaseJSONString()
                }) else { throw TextContentError.changed }
            } else {
                try repository.applyGeneratedSummary(
                    toMeetingId: request.meetingID,
                    document: request.document,
                    tags: request.document.tags
                )
            }
            let projectName = latest.1?.path ?? ""
            let projectURL = latest.1.map {
                request.workspaceURL.appending(path: $0.path, directoryHint: .isDirectory)
            }
            let fileURL = try resolveSummaryFileURL(
                projectURL: projectURL,
                workspaceURL: request.workspaceURL,
                storedSummaryRelativePath: latest
                    .2 ?? (request.previousWorkspaceID == request.workspaceID ? request.previousWorkspaceRelativePath : nil),
                meetingId: request.meetingID,
                summaryFileName: request.summaryFileName
            )
            _ = try writeSummaryFile(
                fileURL: fileURL,
                markdown: renderMarkdown(document: request.document, meeting: meeting, screenshots: screenshots, directory: screenshotDirectory)
            )
            if let relativePath = WorkspaceSummaryFileLocator.relativePath(
                for: fileURL,
                workspaceURL: request.workspaceURL
            ) {
                try repository.updateSummaryWorkspaceRelativePath(
                    forMeetingId: request.meetingID,
                    relativePath: relativePath,
                    expectedWorkspaceID: request.workspaceID
                )
            }
            return LockedSummaryExportResult(fileURL: fileURL, projectName: projectName)
        }
    }

    private static func renderMarkdown(
        document: SummaryDocument, meeting: MeetingRecord, screenshots: [MeetingScreenshotRecord], directory: URL?
    ) -> String {
        let urls: [UUID: URL] = Dictionary(uniqueKeysWithValues: screenshots.compactMap { screenshot in
            guard let directory,
                  let reference = screenshot.localReference ?? screenshot.remoteReference,
                  let source = try? JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(reference.utf8)),
                  source.fileId == screenshot.originalFileId else { return nil }
            return (screenshot.id, directory.appending(path: source.displayCacheKey(cropRect: screenshot.cropRect)))
        })
        return ObsidianMarkdownSummaryRenderer.render(
            document: document,
            context: SummaryMarkdownRenderContext(meetingId: meeting.id, createdAt: meeting.effectiveRecordingStartedAt, screenshotURLs: urls),
            actionItemsHeading: L10n.actionItems
        ).markdown
    }

    private static func referencedScreenshots(for request: LockedSummaryExportRequest, in db: Database) throws -> [MeetingScreenshotRecord] {
        guard try MeetingRecord.fetchOne(db, key: request.meetingID)?.workspaceId == request.workspaceID else { return [] }
        guard try WorkspaceRecord.fetchOne(db, key: request.workspaceID)?.url?.standardizedFileURL.path
            == request.workspaceURL.standardizedFileURL.path else { throw TextContentError.changed }
        return try MeetingScreenshotRecord
            .filter(Column("meetingId") == request.meetingID)
            .filter(request.document.referencedScreenshotIds.contains(Column("id")))
            .select(sql: MeetingScreenshotRecord.metadataSelection)
            .order(Column("id"))
            .fetchAll(db)
    }

    @concurrent
    package static func withWorkspaceMutationLock<T: Sendable>(
        workspaceURL: URL,
        workspaceID: UUID,
        operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try DahliaWorkspaceMutationLock.withLock(
            workspaceURL: workspaceURL,
            workspaceID: workspaceID,
            operation: operation
        )
    }

    package static func resolveSummaryFileURL(
        projectURL: URL?,
        workspaceURL: URL,
        storedSummaryRelativePath: String?,
        meetingId: UUID,
        summaryFileName: String
    ) throws -> URL {
        try SummaryExportService.resolveSummaryFileURL(
            projectURL: projectURL, workspaceURL: workspaceURL,
            storedSummaryRelativePath: storedSummaryRelativePath,
            meetingId: meetingId, summaryFileName: summaryFileName
        )
    }

    package static func writeSummaryFile(fileURL: URL, markdown: String) throws -> URL {
        try SummaryExportService.writeSummaryFile(fileURL: fileURL, markdown: markdown)
    }
}
