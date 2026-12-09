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

/// Owns recording requests, configuration ordering, and start/stop coordination; feature stores own display state.
@MainActor
@Observable
package final class RecordingStore {

    @ObservationIgnored package lazy var details = makeMeetingDetailStore()
    @ObservationIgnored package lazy var batch = makeBatchTranscriptionStore()

    // MARK: - Recording state

    package let liveCaptionStore = LiveCaptionStore()

    package var isListening = false {
        didSet {
            ApplicationDiagnostics.setRecording(isListening)
            synchronizeRecordingActivity()
        }
    }

    package var isFinalizingRecording = false {
        didSet {
            synchronizeRecordingActivity()
            updateCanBeginRecording()
        }
    }

    package var canBeginRecording = true
    package var isRecordingStartPending = false {
        didSet {
            synchronizeRecordingActivity()
            updateCanBeginRecording()
        }
    }

    package var analyzerReady = false
    package var isPreparingAnalyzer = false
    /// Locale changes re-prepare only an analyzer the app asked for; other instances (tests) stay idle.
    package var hasRequestedAnalyzer = false
    package var activeTranscriptionMode: TranscriptionMode?
    package var failedPersistenceMeetingId: UUID?
    /// Error banners keyed by the Meeting they concern, so each shows only on that Meeting; the `nil` key holds errors that concern no Meeting.
    package var errorMessages: [UUID?: String] = [:]
    package var recordingStartFailures: [UUID?: String] = [:]
    package var availableMicrophones: [MicrophoneDevice] = []
    package var defaultInputDeviceID: AudioDeviceID? {
        didSet { updateCanBeginRecording() }
    }

    package var hasResolvedDefaultInputDevice = false {
        didSet { updateCanBeginRecording() }
    }

    package var microphoneSelection: MicrophoneSelection = .systemDefault {
        didSet { updateCanBeginRecording() }
    }

    package var isSystemAudioEnabled = true {
        didSet { updateCanBeginRecording() }
    }

    package var activeControllerSources: Set<RecordingAudioSource> = []
    package var appliedLiveRecognitionLocaleIdentifier: String?
    package let recordingAudioLevelStore = RecordingAudioLevelStore()

    package var transcriptionLocale: String
    package var liveSubtitleLocale: String {
        didSet {
            guard liveSubtitleLocale != oldValue else { return }
            updateFilteredLocales()
            guard !isSynchronizingLiveSubtitleLocale else { return }
            applyLiveSubtitleLocaleChange(from: oldValue, to: liveSubtitleLocale)
        }
    }

    package var supportedLocales: [Locale] = []
    package var filteredLocales: [Locale] = []

    // MARK: - Meeting State

    @ObservationIgnored lazy var summaries = makeSummaryWorkflowStore()

    // MARK: - Summary State

    package var displayedMeetingId: UUID? {
        currentMeetingId ?? draftMeeting?.id
    }

    /// The Meeting that recording errors concern: the one being recorded, or the displayed one before recording starts.
    package var recordingErrorMeetingId: UUID? {
        recordingContext?.meetingId ?? displayedMeetingId
    }

    /// The displayed Meeting's error, or else an error that concerns no Meeting.
    package var errorMessage: String? {
        displayedMeetingId.flatMap { errorMessages[$0] } ?? errorMessages[nil]
    }

    package func setErrorMessage(_ message: String?, meetingId: UUID?) {
        errorMessages[meetingId] = message
    }

    package func dismissErrorMessage() {
        if let meetingId = displayedMeetingId, errorMessages[meetingId] != nil {
            errorMessages[meetingId] = nil
        } else {
            errorMessages[nil] = nil
        }
    }

    package var recordingStartFailure: String? {
        recordingStartFailures[displayedMeetingId]
    }

    package func dismissRecordingStartFailure(meetingId: UUID?) {
        recordingStartFailures[meetingId] = nil
    }

    package func dismissRecordingStartFailure() {
        dismissRecordingStartFailure(meetingId: displayedMeetingId)
    }

    /// Summary タブへの切り替えをリクエストするフラグ。
    package var requestOpenScreenshotID: UUID?

    // MARK: - Note State

    @ObservationIgnored lazy var notes = MeetingNotesStore { [weak self] text in self?.details.saveNote(text: text) }

    // MARK: - Screenshot State

    @ObservationIgnored lazy var screenshotCapture = ScreenshotCaptureStore(
        settings: settings, imageLoader: screenshotImageLoader, captureControl: automaticScreenshotCaptureControl,
        context: { [weak self] in
            guard let self else { return nil }
            return .init(
                isListening: isListening, isRecordingStartPending: isRecordingStartPending, isSummaryGenerating: summaries.isSummaryGenerating,
                activeMeetingID: activeMeetingIdForSessionControls, displayedMeetingID: currentMeetingId,
                activeDatabase: activeDbQueueForSessionControls, displayedDatabase: currentDbQueue,
                workspaceURL: currentWorkspaceURL, sessionID: persistenceService?.recordingSessionId
            )
        },
        reportError: { [weak self] in self?.setErrorMessage($0, meetingId: $1) },
        didFinishDeletion: { [weak self] in self?.summaries.generatePendingBatchSummariesIfReady() }
    )

    // 録音中でなく、文字起こしを表示中の場合 true。

    // MARK: - Recording Context (録音中のナビゲーション時に保持)

    /// 録音中に別トランスクリプトへナビゲーションした際の録音コンテキスト。
    package var recordingContext: RecordingContext?
    package var finalizingMeetingId: UUID?

    /// 録音対象の文字起こし ID。
    /// recordingContext 初期化前（録音開始〜別トランスクリプトへ遷移前）は currentMeetingId で補う。
    package var recordingMeetingId: UUID? {
        recordingContext?.meetingId
            ?? finalizingMeetingId
            ?? ((isListening || isFinalizingRecording) ? currentMeetingId : nil)
    }

    /// 録音中かつ録音対象とは別のトランスクリプトを閲覧中。
    package var isViewingOtherWhileRecording: Bool {
        isListening && recordingContext != nil
    }

    package var activeMeetingIdForSessionControls: UUID? {
        recordingContext?.meetingId ?? currentMeetingId
    }

    package var activeTranscriptStore: TranscriptStore {
        recordingContext?.store ?? store
    }

    package func isRecordingAudioSourceActive(_ source: RecordingAudioSource) -> Bool {
        activeControllerSources.contains(source)
    }

    // MARK: - Runtime ownership

    package var persistenceService: MeetingPersistenceService?
    package var failedPersistenceService: MeetingPersistenceService?
    var failedPersistenceTranscriptStore: TranscriptStore?
    package var failedTranscriptionEventPipeline: TranscriptionEventPipeline?
    package var summaryPersistenceRecoveryTask: Task<String?, Never>?
    package var transcriptionEventPipeline: TranscriptionEventPipeline?
    package var liveCaptionEventRelay: LiveCaptionEventRelay?
    package var activeRecordingTelemetryContext: RecordingTelemetryContext?
    package var recordingStopTask: Task<Void, Never>?
    package var isTerminationRequested = false
    package let recordingSessionController: RecordingSessionController
    package var activeTranscriptionPlan: TranscriptionSessionPlan?
    /// Whether this recording saves confirmed speech while it records, which a live Canvas needs.
    package var savesSpeechWhileRecording: Bool { activeTranscriptionPlan?.persistsRealtimeTranscript == true }
    package var activeRecordingSessionId: UUID?
    package var recordingLifecycle: RecordingLifecycle = .idle {
        didSet { updateCanBeginRecording() }
    }

    package struct RecordingStartReservation: Equatable {
        package let id: UUID

        package init(id: UUID) {
            self.id = id
        }
    }

    package var activeRecordingStartReservation: RecordingStartReservation?

    package let recordingActivity: RecordingActivitySource

    package func synchronizeRecordingActivity() {
        recordingActivity.update(isRecordingStartPending || isListening || isFinalizingRecording ? .active : .idle)
    }

    package var isRecordingLifecycleBusy: Bool {
        recordingLifecycle != .idle || isRecordingStartPending || isFinalizingRecording
    }

    package var isSyncInitialSnapshotUnsafe: Bool {
        isRecordingLifecycleBusy || failedPersistenceService != nil || failedTranscriptionEventPipeline != nil
    }

    package var recordingConfigurationTasks: [Int: Task<Void, Never>] = [:]
    package var nextRecordingConfigurationID = 0
    package var pendingRealtimeRecognitionFailure: (source: RecordingAudioSource?, message: String)?
    /// Non-fatal warnings raised while starting, shown together once recording starts.
    package var pendingStartWarnings: [String] = []
    package var startingMicrophoneSelection: MicrophoneSelection?
    package var startingSystemAudioEnabled: Bool?
    package var startingTranscriptionLocaleIdentifier: String?
    package var startingLiveSubtitleLocaleIdentifier: String?
    package let settings: AppSettings
    package let liveCanvas: LiveCanvasCoordinator
    package let openMainWindow: @MainActor () -> Void
    package var settingsObservation: MainActorObservation<RecordingSettingsSnapshot>?
    package var audioRetentionActivationObservation: MainActorNotificationObservation<Bool>?
    package var isSynchronizingLiveSubtitleLocale = false
    package let audioHardwareQueryService: AudioHardwareQueryService
    package let transcriptTranslationService = TranscriptTranslationService()
    package let automaticScreenshotCaptureControl: AutomaticScreenshotCaptureControl
    package let screenshotImageLoader: ScreenshotImageLoader
    package let summaryWorkflow: SummaryWorkflowCoordinator
    let summaryJobSleeper: SummaryJobSleeper
    let summaryDocumentLoader: SummaryDocumentLoader
    package let usageTelemetryReporter: UsageTelemetryReporter

    package func updateCanBeginRecording() {
        let updatedValue = recordingLifecycle == .idle
            && !isRecordingStartPending
            && !isFinalizingRecording
            && hasEnabledAudioSource
        guard canBeginRecording != updatedValue else { return }
        canBeginRecording = updatedValue
    }

    package var activeDbQueueForSessionControls: (any WriteDatabase)? {
        recordingContext?.dbQueue ?? currentDbQueue
    }

    package let resources: ResourceLocator

    package init(
        resources: ResourceLocator = .unavailable,
        settings: AppSettings = AppSettings(),
        liveCanvas: LiveCanvasCoordinator,
        recordingActivity: RecordingActivitySource = RecordingActivitySource(),
        imageLoader: ScreenshotImageLoader = ScreenshotImageLoader(),
        openMainWindow: @escaping @MainActor () -> Void = {},
        recordingSessionController: RecordingSessionController = RecordingSessionController(
            recognitionFactory: DefaultProgressiveRecognitionSessionFactory(errorReporter: FeatureErrorReporter()),
            recordingActivity: RecordingActivitySource()
        ),
        audioHardwareQueryService: AudioHardwareQueryService = AudioHardwareQueryService(),
        automaticScreenshotCapture: any AutomaticScreenshotCapturing = AutomaticScreenshotCaptureService(reportDiagnostic: FeatureErrorReporter
            .reportScreenshotDiagnostic),
        summaryGenerationRunner: @escaping SummaryGenerationRunner,
        summaryJobSleeper: @escaping SummaryJobSleeper = { try await Task.sleep(for: $0) },
        summaryDocumentLoader: @escaping SummaryDocumentLoader = { meetingId, dbQueue in
            try await TextContentAccess.withContent(meetingId: meetingId, entities: [.summary], dbQueue: dbQueue) {
                try await MeetingReadStore(database: dbQueue).summaryDocument(meetingId: meetingId)
            }
        },
        usageTelemetryReporter: @escaping UsageTelemetryReporter = { event in
            ApplicationDiagnostics.record(event)
        }
    ) {
        self.resources = resources
        self.recordingActivity = recordingActivity
        self.screenshotImageLoader = imageLoader
        self.summaryWorkflow = SummaryWorkflowCoordinator(
            coreScriptURL: resources.url(forResource: "document-core", withExtension: "global.js"),
            contentProvider: imageLoader.contentProvider,
            preferences: settings.preferences.access,
            generate: summaryGenerationRunner
        )
        self.settings = settings
        self.liveCanvas = liveCanvas
        self.openMainWindow = openMainWindow
        transcriptionLocale = settings.transcriptionLocale
        liveSubtitleLocale = settings.liveSubtitleLocale
        self.recordingSessionController = recordingSessionController
        self.audioHardwareQueryService = audioHardwareQueryService
        automaticScreenshotCaptureControl = AutomaticScreenshotCaptureControl(
            capture: automaticScreenshotCapture
        )
        self.summaryJobSleeper = summaryJobSleeper
        self.summaryDocumentLoader = summaryDocumentLoader
        self.usageTelemetryReporter = usageTelemetryReporter
        Task { [weak self] in
            await self?.refreshAvailableMicrophones()
        }

        var previousSettings: RecordingSettingsSnapshot?
        settingsObservation = MainActorObservation(read: {
            RecordingSettingsSnapshot(settings: settings)
        }, receive: { [weak self] current in
            defer { previousSettings = current }
            self?.applySettings(current, previous: previousSettings)
        })

        audioRetentionActivationObservation = MainActorNotificationObservation(
            name: NSApplication.didBecomeActiveNotification, decode: { _ in true }
        ) { [weak self] _ in
            self?.batch.enqueueAudioRetentionOperation { coordinator in
                await coordinator.refreshExpiredAudio()
            }
        }

    }

    package convenience init(
        resources: ResourceLocator = .unavailable,
        settings: AppSettings = AppSettings(),
        liveCanvas: LiveCanvasCoordinator,
        summaryGenerationRunner: @escaping SummaryGenerationRunner,
        availableInputDevicesProvider: @escaping @Sendable () -> [MicrophoneDevice],
        defaultInputDeviceIDProvider: @escaping @Sendable () -> AudioDeviceID?
    ) {
        self.init(resources: resources, settings: settings, liveCanvas: liveCanvas, audioHardwareQueryService: AudioHardwareQueryService(
            availableInputDevicesProvider: availableInputDevicesProvider,
            defaultInputDeviceIDProvider: defaultInputDeviceIDProvider
        ), summaryGenerationRunner: summaryGenerationRunner)
    }

}
