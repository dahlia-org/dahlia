import AppKit
import CoreAudio
import CoreMedia
import DahliaAI
import DahliaCapture
import DahliaDomain
import DahliaFoundation
import DahliaRecordingWorkflow
import Observation
import Speech
import SwiftUI
import UniformTypeIdentifiers

package extension RecordingStore {
    func makeMeetingDetailStore() -> MeetingDetailStore {
        MeetingDetailStore(
            resources: resources,
            settings: settings, notes: notes, summaries: summaries, screenshotCapture: screenshotCapture, batch: batch,
            context: { [weak self] in
                guard let self else { return .init() }
                return .init(
                    isListening: isListening, isRecordingStartPending: isRecordingStartPending, isFinalizingRecording: isFinalizingRecording,
                    isStartingRecording: { if case .starting = recordingLifecycle { true } else { false } }(),
                    recordingMeetingId: recordingMeetingId, recordingContext: recordingContext
                )
            },
            actions: .init(
                reportError: { [weak self] in self?.setErrorMessage($0, meetingId: $1) },
                saveRecordingContext: { [weak self] in self?.saveRecordingContextIfNeeded() },
                clearRecordingContext: { [weak self] in self?.recordingContext = nil },
                updateRecordingWorkspace: { [weak self] in self?.updateRecordingWorkspace($0) }
            )
        )
    }

    func updateRecordingWorkspace(_ workspaceURL: URL?) {
        guard var context = recordingContext else { return }
        context.workspaceURL = workspaceURL
        context.projectURL = context.projectName.flatMap { workspaceURL?.appending(path: $0, directoryHint: .isDirectory) }
        recordingContext = context
    }

    var store: TranscriptStore {
        get { details.store }
        set { details.store = newValue }
    }

    var currentMeetingId: UUID? {
        get { details.currentMeetingId }
        set { details.currentMeetingId = newValue }
    }

    var currentProjectURL: URL? {
        get { details.currentProjectURL }
        set { details.currentProjectURL = newValue }
    }

    var currentProjectId: UUID? {
        get { details.currentProjectId }
        set { details.currentProjectId = newValue }
    }

    var currentProjectName: String? {
        get { details.currentProjectName }
        set { details.currentProjectName = newValue }
    }

    var currentWorkspaceURL: URL? {
        get { details.currentWorkspaceURL }
        set { details.currentWorkspaceURL = newValue }
    }

    var draftMeeting: DraftMeeting? {
        get { details.draftMeeting }
        set { details.draftMeeting = newValue }
    }

    var pendingDraftMaterializations: [DraftMeetingMaterialization] {
        get { details.pendingDraftMaterializations }
        set { details.pendingDraftMaterializations = newValue }
    }

    var currentDbQueue: (any WriteDatabase)? {
        get { details.currentDbQueue }
        set { details.currentDbQueue = newValue }
    }

    var documentPersistence: DocumentPersistence? {
        get { details.documentPersistence }
        set { details.documentPersistence = newValue }
    }

    var documentDatabaseQueue: (any WriteDatabase)? { details.documentDatabaseQueue }
    var currentMeetingHasTranscriptSegments: Bool {
        get { details.currentMeetingHasTranscriptSegments }
        set { details.currentMeetingHasTranscriptSegments = newValue }
    }

    var hasDraftMeeting: Bool { details.hasDraftMeeting }
    var draftMeetingTitle: String { details.draftMeetingTitle }
    var isViewingHistory: Bool { details.isViewingHistory }
    var selectedProjectName: String? { details.selectedProjectName }

    func makeBatchTranscriptionStore() -> BatchTranscriptionStore {
        BatchTranscriptionStore(
            settings: settings, summaryWorkflow: summaryWorkflow, summaries: summaries, telemetry: usageTelemetryReporter,
            context: { [weak self] in
                guard let self else { return .init() }
                return .init(
                    currentMeetingId: currentMeetingId, currentDbQueue: currentDbQueue, currentWorkspaceURL: currentWorkspaceURL,
                    transcriptionLocale: transcriptionLocale, supportedLocales: supportedLocales, isListening: isListening,
                    isBatchRecording: isBatchRecording, recordingMeetingId: recordingMeetingId
                )
            },
            actions: .init(
                reportError: { [weak self] in self?.setErrorMessage($0, meetingId: $1) },
                reloadMeeting: { [weak self] in await self?.details.reloadCurrentMeetingAfterBatchCompletion(meetingId: $0) },
                setProject: { [weak self] in self?.details.setExplicitProjectContext(projectURL: $0, projectId: $1, projectName: $2) },
                openMainWindow: openMainWindow
            )
        )
    }

    func makeSummaryWorkflowStore() -> SummaryWorkflowStore {
        SummaryWorkflowStore(
            workflow: summaryWorkflow, contentProvider: screenshotImageLoader.contentProvider, settings: settings, sleeper: summaryJobSleeper,
            documentLoader: summaryDocumentLoader,
            telemetry: usageTelemetryReporter,
            context: { [weak self] in
                guard let self else { return nil }
                return .init(
                    meetingID: currentMeetingId, database: currentDbQueue, workspaceURL: currentWorkspaceURL,
                    projectID: currentProjectId, projectURL: currentProjectURL, projectName: selectedProjectName,
                    timeBase: store.timeBase, recordingSessions: store.recordingSessions,
                    isFinalizingRecording: isFinalizingRecording, batchState: batch.batchTranscriptionState,
                    isDeletingScreenshots: screenshotCapture.isDeletingScreenshots, screenshots: screenshotCapture.screenshotStore.records
                )
            },
            pipeline: { [weak self] in self?.batch.postRecordingPipeline },
            actions: .init(
                saveNote: { [weak self] in self?.details.saveNoteImmediately() },
                recoverPersistence: { [weak self] in await self?.recoverFailedPersistenceForSummary() },
                recordBatchTelemetry: { [weak self] in self?.batch.recordBatchTranscriptionTelemetry($0) },
                cancelBatchTelemetry: { [weak self] in self?.batch.activeBatchTelemetrySessionIDs.remove($0) },
                removePendingBatchSummaryFlow: { [weak self] in self?.batch.removePendingBatchSummaryFlow(for: $0, removesJobFromDisplay: $1) },
                restoreProcessing: { [weak self] in try await self?.batch.restoreRecordingProcessing(dbQueue: $0) },
                reportError: { [weak self] in self?.setErrorMessage($0, meetingId: $1) }
            )
        )
    }

    /// 録音コンテキストをバックアップする（初回ナビゲーション時のみ）。
    func saveRecordingContextIfNeeded() {
        guard recordingContext == nil else { return }
        recordingContext = RecordingContext(
            meetingId: currentMeetingId,
            store: store,
            projectURL: currentProjectURL,
            projectId: currentProjectId,
            projectName: currentProjectName,
            workspaceURL: currentWorkspaceURL,
            dbQueue: currentDbQueue,
            batchTranscriptionState: batch.batchTranscriptionState
        )
    }

    // UI 状態をリセットし、次の文字起こし読み込みに備える。

    // 現在の文字起こしコンテキスト（ID・プロジェクト情報）をセットする。

}
