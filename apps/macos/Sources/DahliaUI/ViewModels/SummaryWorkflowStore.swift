import AppKit
import DahliaAI
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Foundation
import Observation
import SwiftUI

/// Owns Summary requests, job presentation, and replaceable document projections.
@MainActor
@Observable
package final class SummaryWorkflowStore {
    package struct Context {
        package let meetingID: UUID?
        package let database: (any WriteDatabase)?
        package let workspaceURL: URL?
        package let projectID: UUID?
        package let projectURL: URL?
        package let projectName: String?
        package let timeBase: Date
        package let recordingSessions: [RecordingSessionTimeline]
        package let isFinalizingRecording: Bool
        package let batchState: BatchTranscriptionState?
        package let isDeletingScreenshots: Bool
        package var screenshots: [MeetingScreenshotRecord] = []

        package init(
            meetingID: UUID? = nil,
            database: (any WriteDatabase)? = nil,
            workspaceURL: URL? = nil,
            projectID: UUID? = nil,
            projectURL: URL? = nil,
            projectName: String? = nil,
            timeBase: Date,
            recordingSessions: [RecordingSessionTimeline],
            isFinalizingRecording: Bool,
            batchState: BatchTranscriptionState? = nil,
            isDeletingScreenshots: Bool,
            screenshots: [MeetingScreenshotRecord] = []
        ) {
            self.meetingID = meetingID
            self.database = database
            self.workspaceURL = workspaceURL
            self.projectID = projectID
            self.projectURL = projectURL
            self.projectName = projectName
            self.timeBase = timeBase
            self.recordingSessions = recordingSessions
            self.isFinalizingRecording = isFinalizingRecording
            self.batchState = batchState
            self.isDeletingScreenshots = isDeletingScreenshots
            self.screenshots = screenshots
        }
    }

    package struct Actions {
        package var saveNote: @MainActor () -> Void
        package var recoverPersistence: @MainActor () async -> String?
        package var recordBatchTelemetry: @MainActor (BatchTranscriptionState) -> Void
        package var cancelBatchTelemetry: @MainActor (UUID) -> Void
        package var removePendingBatchSummaryFlow: @MainActor (UUID, Bool) -> Void
        package var restoreProcessing: @MainActor (any WriteDatabase) async throws -> Void
        package var reportError: @MainActor (String?, UUID?) -> Void

        package init(
            saveNote: @escaping @MainActor () -> Void,
            recoverPersistence: @escaping @MainActor () async -> String?,
            recordBatchTelemetry: @escaping @MainActor (BatchTranscriptionState) -> Void,
            cancelBatchTelemetry: @escaping @MainActor (UUID) -> Void,
            removePendingBatchSummaryFlow: @escaping @MainActor (UUID, Bool) -> Void,
            restoreProcessing: @escaping @MainActor (any WriteDatabase) async throws -> Void,
            reportError: @escaping @MainActor (String?, UUID?) -> Void
        ) {
            self.saveNote = saveNote
            self.recoverPersistence = recoverPersistence
            self.recordBatchTelemetry = recordBatchTelemetry
            self.cancelBatchTelemetry = cancelBatchTelemetry
            self.removePendingBatchSummaryFlow = removePendingBatchSummaryFlow
            self.restoreProcessing = restoreProcessing
            self.reportError = reportError
        }
    }

    package typealias SummaryGenerationRequest = SummaryWorkflowRequest
    package typealias PendingBatchSummaryRequest = SummaryRequestQueue.Pending
    package typealias SummaryGenerationPreparationError = SummaryWorkflowPreparationError

    package var summaryGenerationJobs: [SummaryGenerationJob] = []
    package var summaryGeneratingMeetingIDs: Set<UUID> = []
    package let summaryRequests = SummaryRequestQueue()
    package var summaryErrorsByMeetingId: [UUID: String] = [:]
    package var lastSummaryURL: URL?
    package var currentSummaryGoogleFileId: String?
    package var currentSummaryDocument: SummaryDocument?
    package var requestShowSummaryTab = false
    var summaryReloadTask: Task<Void, Never>?
    package internal(set) var summaryProjectionGeneration: UInt64 = 0
    package internal(set) var isSummaryWorkflowStopping = false

    package let context: @MainActor () -> Context?
    let pipeline: @MainActor () -> PostRecordingPipeline?
    let settings: AppSettings
    private let actions: Actions
    let usageTelemetryReporter: UsageTelemetryReporter
    package let contentProvider: ScreenshotContentProvider
    let summaryWorkflow: SummaryWorkflowCoordinator
    let summaryJobSleeper: SummaryJobSleeper
    private let summaryDocumentLoader: SummaryDocumentLoader

    package init(
        workflow: SummaryWorkflowCoordinator,
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider(),
        settings: AppSettings,
        sleeper: @escaping SummaryJobSleeper,
        documentLoader: @escaping SummaryDocumentLoader,
        telemetry: @escaping UsageTelemetryReporter,
        context: @escaping @MainActor () -> Context?,
        pipeline: @escaping @MainActor () -> PostRecordingPipeline?,
        actions: Actions
    ) {
        self.contentProvider = contentProvider
        summaryWorkflow = workflow
        self.settings = settings
        summaryJobSleeper = sleeper
        summaryDocumentLoader = documentLoader
        usageTelemetryReporter = telemetry
        self.context = context
        self.pipeline = pipeline
        self.actions = actions
    }

    package var currentMeetingId: UUID? { context()?.meetingID }
    package var currentDbQueue: (any WriteDatabase)? { context()?.database }
    var currentWorkspaceURL: URL? { context()?.workspaceURL }
    var currentProjectId: UUID? { context()?.projectID }
    var currentProjectURL: URL? { context()?.projectURL }
    var selectedProjectName: String? { context()?.projectName }
    private var isFinalizingRecording: Bool { context()?.isFinalizingRecording ?? true }
    private var batchTranscriptionState: BatchTranscriptionState? { context()?.batchState }
    var postRecordingPipeline: PostRecordingPipeline? { pipeline() }

    func saveNoteImmediately() { actions.saveNote() }
    func recoverFailedPersistenceForSummary() async -> String? { await actions.recoverPersistence() }
    func recordBatchTranscriptionTelemetry(_ state: BatchTranscriptionState) { actions.recordBatchTelemetry(state) }
    func cancelBatchTelemetry(_ id: UUID) { actions.cancelBatchTelemetry(id) }
    func removePendingBatchSummaryFlow(_ id: UUID, _ removesJob: Bool) { actions.removePendingBatchSummaryFlow(id, removesJob) }
    func restoreRecordingProcessing(_ database: any WriteDatabase) async throws { try await actions.restoreProcessing(database) }
    package func setErrorMessage(_ message: String?, meetingId: UUID?) { actions.reportError(message, meetingId) }

    package func stop() async {
        isSummaryWorkflowStopping = true
        summaryReloadTask?.cancel()
        await summaryWorkflow.stop()
    }

    package func resetSummaryState() {
        summaryReloadTask?.cancel()
        summaryReloadTask = nil
        summaryProjectionGeneration &+= 1
        currentSummaryDocument = nil
        currentSummaryGoogleFileId = nil
        lastSummaryURL = nil
        requestShowSummaryTab = false
    }

    package func applyLoaded(document: SummaryDocument?, googleFileID: String?, exportURL: URL?, expectedGeneration: UInt64) {
        guard summaryProjectionGeneration == expectedGeneration else { return }
        currentSummaryDocument = document
        currentSummaryGoogleFileId = googleFileID
        lastSummaryURL = exportURL
    }

    package func applyPromotedSummary(_ document: SummaryDocument, meetingID: UUID) {
        guard currentMeetingId == meetingID else { return }
        summaryReloadTask?.cancel()
        summaryReloadTask = nil
        summaryProjectionGeneration &+= 1
        currentSummaryDocument = document
        currentSummaryGoogleFileId = nil
        lastSummaryURL = nil
    }

    /// サマリーだけを DB から読み込み直す。
    /// MCP ヘルパーのような別プロセスの書き込みは GRDB の `ValueObservation` では検知できないため、
    /// Workspace の変更通知を受けた側から呼ぶ。編集中のノートを上書きしないよう `reloadMeetingDetail` は使わない。
    package func reloadSummaryDocument() {
        guard let meetingId = currentMeetingId,
              let dbQueue = currentDbQueue else { return }
        summaryReloadTask?.cancel()
        summaryProjectionGeneration &+= 1
        let generation = summaryProjectionGeneration
        summaryReloadTask = Task { [weak self, meetingId, dbQueue] in
            guard let self else { return }
            let document: SummaryDocument?
            do {
                document = try await self.summaryDocumentLoader(meetingId, dbQueue)
            } catch {
                return
            }
            guard !Task.isCancelled,
                  self.summaryProjectionGeneration == generation,
                  self.currentMeetingId == meetingId else { return }
            self.currentSummaryDocument = document
        }
    }

    package var currentSummaryGoogleFileURL: URL? {
        guard let fileId = currentSummaryGoogleFileId?.nilIfBlank else { return nil }
        return URL(string: "https://docs.google.com/document/d/\(fileId)/edit")
    }

    package var hasCurrentMeetingSummary: Bool {
        guard let currentSummaryDocument else { return false }
        return !currentSummaryDocument.sections.isEmpty || !currentSummaryDocument.actionItems.isEmpty
    }

    package var canShareCurrentSummary: Bool {
        guard let currentSummaryDocument else { return false }
        return currentSummaryDocument.title.nilIfBlank != nil
            || !currentSummaryDocument.sections.isEmpty
            || !currentSummaryDocument.actionItems.isEmpty
    }

    package var isSummaryGenerating: Bool {
        currentMeetingId.map(isSummaryGenerating(meetingId:)) ?? false
    }

    package var summaryError: String? {
        currentMeetingId.flatMap { summaryErrorsByMeetingId[$0] }
    }

    var canStartManualSummaryGeneration: Bool {
        context() != nil && !isFinalizingRecording && context()?.isDeletingScreenshots != true
    }

    /// 手動で要約を実行できるかどうか。
    package var canGenerateSummary: Bool {
        guard canStartManualSummaryGeneration,
              let currentMeetingId,
              !isSummaryGenerating(meetingId: currentMeetingId) else { return false }
        if case .recording? = batchTranscriptionState { return true }
        return batchTranscriptionState?.blocksSummaryGeneration != true
    }

}
