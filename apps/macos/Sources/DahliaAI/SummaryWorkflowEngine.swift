import DahliaDomain
import DahliaFoundation
import Foundation

/// Executes generation and durable writes independently of the selected meeting and UI progress model.
package struct SummaryWorkflowEngine: Sendable {
    package enum Event: Sendable {
        case generating, saving, saved(SummaryDocument)
        case exporting, exported(URL), exportFailed(any Error), exportSkipped
    }

    package let coreScriptURL: URL?
    package let generate: SummaryGenerationRunner
    package let contentProvider: ScreenshotContentProvider

    package init(
        coreScriptURL: URL?,
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider(),
        generate: @escaping SummaryGenerationRunner
    ) {
        self.coreScriptURL = coreScriptURL
        self.contentProvider = contentProvider
        self.generate = generate
    }

    @concurrent
    package func execute(
        request: SummaryWorkflowRequest,
        sessionID: UUID?,
        jobID: UUID,
        onEvent: @Sendable (Event) -> Void = { _ in }
    ) async throws {
        let processing = try await SummaryExecutionStore(database: request.dbQueue).processing(sessionID: sessionID, jobID: jobID)
        guard request.options.source != .audio else { throw SummaryWorkflowPreparationError.meetingUnavailable }
        try Task.checkCancellation()
        let expectation = try await SummaryExecutionStore(database: request.dbQueue).beginSummary(
            meetingId: request.meetingId,
            sessionID: sessionID,
            jobID: jobID,
            processing: processing
        )
        let summaryInput = try await TextContentAccess.withContent(meetingId: request.meetingId, dbQueue: request.dbQueue) {
            try FullTranscriptLoader.summaryInput(
                meetingId: request.meetingId, dbQueue: request.dbQueue,
                recordingSessions: request.recordingSessions, timeBase: request.recordingStartedAt
            )
        }
        guard !summaryInput.text.isEmpty else { throw SummaryWorkflowPreparationError.emptyTranscript }
        let exportFailure = try await run(
            request: request, summaryInput: summaryInput, expectation: expectation,
            savedResult: processing?.generatedSummary, onEvent: onEvent
        )
        if let sessionID {
            try await RecordingProcessingStore(database: request.dbQueue).update(
                sessionID: sessionID, expectedJobID: jobID,
                stage: exportFailure == nil ? .succeeded : .failed, error: exportFailure
            )
        }
    }

    @concurrent
    @discardableResult
    package func run(
        request: SummaryWorkflowRequest,
        summaryInput: FullTranscriptSummaryInput,
        expectation: SummaryGenerationExpectation,
        savedResult: GeneratedSummary?,
        onEvent: @Sendable (Event) -> Void = { _ in }
    ) async throws -> String? {
        let meetingId = request.meetingId
        let reads = MeetingReadStore(database: request.dbQueue)

        let screenshots = try reads.fetchScreenshots(forMeetingId: meetingId)
        let summaryScreenshots = try reads.fetchSummaryScreenshots(forMeetingId: meetingId)
        let calendarEvent = try reads.fetchCalendarEvent(forMeetingId: meetingId)
        onEvent(.generating)

        let generatedSummary = try await generatedSummary(
            request: request, summaryInput: summaryInput, savedResult: savedResult,
            screenshots: screenshots, summaryScreenshots: summaryScreenshots, calendarEvent: calendarEvent
        )

        try Task.checkCancellation()
        if let sessionID = expectation.recordingSessionID {
            try await SummaryExecutionStore(database: request.dbQueue).saveGeneratedSummary(
                meetingId: meetingId,
                sessionID: sessionID,
                expectation: expectation,
                generatedSummary: generatedSummary
            )
        }
        onEvent(.saving)
        let previousWorkspaceExport = try await SummaryExecutionStore(database: request.dbQueue).previousExport(meetingId: meetingId)
        try MeetingWriteStore(database: request.dbQueue).applyGeneratedSummary(
            toMeetingId: meetingId, document: generatedSummary.document,
            tags: generatedSummary.document.tags, expectation: expectation
        )
        onEvent(.saved(generatedSummary.document))

        return try await export(
            request: request, summaryInput: summaryInput, generatedSummary: generatedSummary,
            screenshots: screenshots, previousWorkspaceExport: previousWorkspaceExport, onEvent: onEvent
        )
    }

    private func generatedSummary(
        request: SummaryWorkflowRequest,
        summaryInput: FullTranscriptSummaryInput,
        savedResult: GeneratedSummary?,
        screenshots: [MeetingScreenshotRecord],
        summaryScreenshots: [MeetingScreenshotRecord],
        calendarEvent: CalendarEventRecord?
    ) async throws -> GeneratedSummary {
        let meetingId = request.meetingId
        let promptProjectName = request.projectName.nilIfBlank
        let documents = DocumentPersistence(
            dbQueue: request.dbQueue,
            coreScriptURL: coreScriptURL
        )
        let documentText: String = if case nil = savedResult {
            try await documents.prepare(meetingID: meetingId).projection.text
        } else { "" }
        return if let savedResult {
            // A saved result may come from an earlier app version, so its Markdown can embed screenshots the
            // way that version exported them. Re-render it to embed the current originals.
            SummaryService.GeneratedSummary(
                document: savedResult.document,
                fileName: savedResult.fileName,
                markdown: ObsidianMarkdownSummaryRenderer.render(
                    document: savedResult.document,
                    context: SummaryRenderContext(meetingId: meetingId, createdAt: request.recordingStartedAt, screenshots: screenshots)
                ).markdown
            )
        } else { try await generate(SummaryGenerationRunnerInput(
            promptContext: SummaryPromptContext(
                meetingId: meetingId,
                recordedAt: request.recordingStartedAt,
                calendarEvent: calendarEvent,
                projectName: promptProjectName,
                projectDescription: request.projectDescription
            ),
            transcriptText: summaryInput.text,
            noteText: documentText.nilIfBlank,
            screenshots: summaryScreenshots,
            recordingSessions: request.recordingSessions,
            generationSettings: request.generationSettings
        )) }

    }

    private func export(
        request: SummaryWorkflowRequest,
        summaryInput: FullTranscriptSummaryInput,
        generatedSummary: GeneratedSummary,
        screenshots: [MeetingScreenshotRecord],
        previousWorkspaceExport: (workspaceID: UUID?, relativePath: String?),
        onEvent: @Sendable (Event) -> Void
    ) async throws -> String? {
        do {
            try Task.checkCancellation()
            try await exportFiles(
                request: request, summaryInput: summaryInput, generatedSummary: generatedSummary,
                screenshots: screenshots, previousWorkspaceExport: previousWorkspaceExport, onEvent: onEvent
            )
            return nil
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            onEvent(.exportFailed(error))
            return error.localizedDescription
        }
    }

    private func exportFiles(
        request: SummaryWorkflowRequest,
        summaryInput: FullTranscriptSummaryInput,
        generatedSummary: GeneratedSummary,
        screenshots: [MeetingScreenshotRecord],
        previousWorkspaceExport: (workspaceID: UUID?, relativePath: String?),
        onEvent: @Sendable (Event) -> Void
    ) async throws {
        let meetingId = request.meetingId
        let exportOptions = request.options.exportOptions
        let currentWorkspace: WorkspaceRecord? = if exportOptions.exportsToWorkspace {
            try await SummaryExecutionStore(database: request.dbQueue).workspace(meetingId: meetingId)
        } else {
            nil
        }
        if exportOptions.exportsToWorkspace, let workspaceURL = currentWorkspace?.url {
            onEvent(.exporting)
            guard let workspaceID = currentWorkspace?.id else {
                throw SummaryWorkflowPreparationError.meetingUnavailable
            }
            guard let exportResult = try await WorkspaceSummaryExportService.exportSummary(
                .init(
                    workspaceURL: workspaceURL,
                    workspaceID: workspaceID,
                    meetingID: meetingId,
                    dbQueue: request.dbQueue,
                    document: generatedSummary.document,
                    summaryFileName: generatedSummary.fileName,
                    summaryMarkdown: generatedSummary.markdown,
                    isAlreadyPersisted: true,
                    previousWorkspaceRelativePath: previousWorkspaceExport.relativePath,
                    previousWorkspaceID: previousWorkspaceExport.workspaceID
                ),
                contentProvider: contentProvider
            ) else {
                throw SummaryWorkflowPreparationError.meetingUnavailable
            }
            try await WorkspaceSummaryExportService.exportSupportingArtifacts(
                workspaceURL: workspaceURL,
                meetingId: meetingId,
                projectName: exportResult.projectName,
                createdAt: request.recordingStartedAt,
                segments: summaryInput.segments,
                recordingSessions: request.recordingSessions,
                screenshots: screenshots, contentProvider: contentProvider, dbQueue: request.dbQueue
            )
            onEvent(.exported(exportResult.fileURL))
        } else if exportOptions.exportsToWorkspace {
            onEvent(.exportSkipped)
        }
    }
}
