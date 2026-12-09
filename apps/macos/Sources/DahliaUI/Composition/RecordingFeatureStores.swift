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

/// The composition boundary constructs and connects independent feature stores once, before observation.
@MainActor
package struct RecordingFeatureStores {
    package let details: MeetingDetailStore
    package let batch: BatchTranscriptionStore
    package let summaries: SummaryWorkflowStore
    package let notes: MeetingNotesStore
    package let screenshotCapture: ScreenshotCaptureStore
    private let context: Context

    package init(
        resources: ResourceLocator,
        settings: AppSettings,
        imageLoader: ScreenshotImageLoader,
        openMainWindow: @escaping @MainActor () -> Void,
        automaticScreenshotCapture: any AutomaticScreenshotCapturing,
        summaryGenerationRunner: @escaping SummaryGenerationRunner,
        summaryJobSleeper: @escaping SummaryJobSleeper,
        summaryDocumentLoader: @escaping SummaryDocumentLoader,
        telemetry: @escaping UsageTelemetryReporter
    ) {
        let context = Context()
        self.context = context
        let workflow = SummaryWorkflowCoordinator(
            coreScriptURL: resources.url(forResource: "document-core", withExtension: "global.js"),
            contentProvider: imageLoader.contentProvider, preferences: settings.preferences.access,
            generate: summaryGenerationRunner
        )
        let notes = MeetingNotesStore { [context] text in context.recording?.details.saveNote(text: text) }
        self.notes = notes
        let summaries = Self.makeSummaryWorkflowStore(
            context: context, settings: settings, summaryWorkflow: workflow, imageLoader: imageLoader,
            sleeper: summaryJobSleeper, documentLoader: summaryDocumentLoader, telemetry: telemetry
        )
        self.summaries = summaries
        let batch = Self.makeBatchTranscriptionStore(
            context: context, settings: settings, summaryWorkflow: workflow, summaries: summaries,
            telemetry: telemetry, openMainWindow: openMainWindow
        )
        self.batch = batch
        let screenshotCapture = ScreenshotCaptureStore(
            settings: settings, imageLoader: imageLoader,
            captureControl: AutomaticScreenshotCaptureControl(capture: automaticScreenshotCapture),
            context: { [context] in
                guard let recording = context.recording else { return nil }
                return .init(
                    isListening: recording.isListening, isRecordingStartPending: recording.isRecordingStartPending,
                    isSummaryGenerating: recording.summaries.isSummaryGenerating,
                    activeMeetingID: recording.activeMeetingIdForSessionControls, displayedMeetingID: recording.currentMeetingId,
                    activeDatabase: recording.activeDbQueueForSessionControls, displayedDatabase: recording.currentDbQueue,
                    workspaceURL: recording.currentWorkspaceURL, sessionID: recording.persistenceService?.recordingSessionId
                )
            },
            reportError: { [context] in context.recording?.setErrorMessage($0, meetingId: $1) },
            didFinishDeletion: { [context] in context.recording?.summaries.generatePendingBatchSummariesIfReady() }
        )
        self.screenshotCapture = screenshotCapture
        details = Self.makeMeetingDetailStore(
            context: context, resources: resources, settings: settings, notes: notes, summaries: summaries,
            screenshotCapture: screenshotCapture, batch: batch
        )
    }

    package func bind(to recording: RecordingStore) { context.recording = recording }

    @MainActor private final class Context {
        weak var recording: RecordingStore?
    }

    private static func makeMeetingDetailStore(
        context: Context,
        resources: ResourceLocator,
        settings: AppSettings,
        notes: MeetingNotesStore,
        summaries: SummaryWorkflowStore,
        screenshotCapture: ScreenshotCaptureStore,
        batch: BatchTranscriptionStore
    ) -> MeetingDetailStore {
        MeetingDetailStore(
            resources: resources,
            settings: settings, notes: notes, summaries: summaries, screenshotCapture: screenshotCapture, batch: batch,
            context: { [context] in
                guard let recording = context.recording else { return .init() }
                return .init(
                    isListening: recording.isListening, isRecordingStartPending: recording.isRecordingStartPending,
                    isFinalizingRecording: recording.isFinalizingRecording,
                    isStartingRecording: { if case .starting = recording.recordingLifecycle { true } else { false } }(),
                    recordingMeetingId: recording.recordingMeetingId, recordingContext: recording.recordingContext
                )
            },
            actions: .init(
                reportError: { [context] in context.recording?.setErrorMessage($0, meetingId: $1) },
                saveRecordingContext: { [context] in context.recording?.saveRecordingContextIfNeeded() },
                clearRecordingContext: { [context] in context.recording?.recordingContext = nil },
                updateRecordingWorkspace: { [context] in context.recording?.updateRecordingWorkspace($0) }
            )
        )
    }

    private static func makeBatchTranscriptionStore(
        context: Context,
        settings: AppSettings,
        summaryWorkflow: SummaryWorkflowCoordinator,
        summaries: SummaryWorkflowStore,
        telemetry: @escaping UsageTelemetryReporter,
        openMainWindow: @escaping @MainActor () -> Void
    ) -> BatchTranscriptionStore {
        BatchTranscriptionStore(
            settings: settings, summaryWorkflow: summaryWorkflow, summaries: summaries, telemetry: telemetry,
            context: { [context] in
                guard let recording = context.recording else { return .init() }
                return .init(
                    currentMeetingId: recording.currentMeetingId, currentDbQueue: recording.currentDbQueue,
                    currentWorkspaceURL: recording.currentWorkspaceURL,
                    transcriptionLocale: recording.transcriptionLocale, supportedLocales: recording.supportedLocales,
                    isListening: recording.isListening,
                    isBatchRecording: recording.isBatchRecording, recordingMeetingId: recording.recordingMeetingId
                )
            },
            actions: .init(
                reportError: { [context] in context.recording?.setErrorMessage($0, meetingId: $1) },
                reloadMeeting: { [context] in await context.recording?.details.reloadCurrentMeetingAfterBatchCompletion(meetingId: $0) },
                setProject: { [context] in context.recording?.details.setExplicitProjectContext(projectURL: $0, projectId: $1, projectName: $2) },
                openMainWindow: openMainWindow
            )
        )
    }

    private static func makeSummaryWorkflowStore(
        context: Context,
        settings: AppSettings,
        summaryWorkflow: SummaryWorkflowCoordinator,
        imageLoader: ScreenshotImageLoader,
        sleeper: @escaping SummaryJobSleeper,
        documentLoader: @escaping SummaryDocumentLoader,
        telemetry: @escaping UsageTelemetryReporter
    ) -> SummaryWorkflowStore {
        SummaryWorkflowStore(
            workflow: summaryWorkflow, contentProvider: imageLoader.contentProvider, settings: settings, sleeper: sleeper,
            documentLoader: documentLoader,
            telemetry: telemetry,
            context: { [context] in
                guard let recording = context.recording else { return nil }
                return .init(
                    meetingID: recording.currentMeetingId, database: recording.currentDbQueue, workspaceURL: recording.currentWorkspaceURL,
                    projectID: recording.currentProjectId, projectURL: recording.currentProjectURL, projectName: recording.selectedProjectName,
                    timeBase: recording.store.timeBase, recordingSessions: recording.store.recordingSessions,
                    isFinalizingRecording: recording.isFinalizingRecording, batchState: recording.batch.batchTranscriptionState,
                    isDeletingScreenshots: recording.screenshotCapture.isDeletingScreenshots,
                    screenshots: recording.screenshotCapture.screenshotStore.records
                )
            },
            pipeline: { [context] in context.recording?.batch.postRecordingPipeline },
            actions: .init(
                saveNote: { [context] in context.recording?.details.saveNoteImmediately() },
                recoverPersistence: { [context] in await context.recording?.recoverFailedPersistenceForSummary() },
                recordBatchTelemetry: { [context] in context.recording?.batch.recordBatchTranscriptionTelemetry($0) },
                cancelBatchTelemetry: { [context] in context.recording?.batch.activeBatchTelemetrySessionIDs.remove($0) },
                removePendingBatchSummaryFlow: { [context] meetingID, removesJob in
                    context.recording?.batch.removePendingBatchSummaryFlow(for: meetingID, removesJobFromDisplay: removesJob)
                },
                restoreProcessing: { [context] in try await context.recording?.batch.restoreRecordingProcessing(dbQueue: $0) },
                reportError: { [context] in context.recording?.setErrorMessage($0, meetingId: $1) }
            )
        )
    }
}
