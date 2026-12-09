@preconcurrency import AVFoundation
import CoreAudio
import CoreMedia
import DahliaFoundation
import Foundation

/// 物理capture、progressive認識、CAF録音をセッション単位で所有し、ライフサイクルを直列化する。
package actor RecordingSessionController {
    package typealias EventHandler = ProgressiveTranscriptionEventHandler
    package typealias RuntimeFailureHandler = @MainActor @Sendable (
        _ source: RecordingAudioSource?,
        _ message: String,
        _ isFatal: Bool
    ) -> Void
    package typealias AudioLevelHandler = @MainActor @Sendable (
        _ source: RecordingAudioSource,
        _ level: Double
    ) -> Void

    package struct SourceConfiguration: Equatable {
        package let source: RecordingAudioSource
        package let captureDeviceID: AudioDeviceID?
        package let forcesEchoCancellationForExternalMicrophone: Bool

        package init(
            source: RecordingAudioSource,
            captureDeviceID: AudioDeviceID? = nil,
            forcesEchoCancellationForExternalMicrophone: Bool = false
        ) {
            self.source = source
            self.captureDeviceID = captureDeviceID
            self.forcesEchoCancellationForExternalMicrophone = forcesEchoCancellationForExternalMicrophone
        }
    }

    package struct PreparationRequest {
        package let sessionId: UUID
        package let startedAt: Date
        package let plan: TranscriptionSessionPlan
        package let transcriptionLocale: Locale
        package let liveRecognitionLocale: Locale
        package let sources: [SourceConfiguration]
        package let batchRecordingFactory: (any BatchRecordingSessionFactory)?
        package let batchSampleRate: Double?
        package let translateSegment: ProgressiveSegmentTranslationHandler?
        package let batchScheduler: (any BatchTranscriptionScheduling)?

        package init(
            sessionId: UUID,
            startedAt: Date,
            plan: TranscriptionSessionPlan,
            locale: Locale,
            liveRecognitionLocale: Locale? = nil,
            sources: [SourceConfiguration],
            batchRecordingFactory: (any BatchRecordingSessionFactory)? = nil,
            batchSampleRate: Double? = nil,
            translateSegment: ProgressiveSegmentTranslationHandler? = nil,
            batchScheduler: (any BatchTranscriptionScheduling)? = nil
        ) {
            self.sessionId = sessionId
            self.startedAt = startedAt
            self.plan = plan
            transcriptionLocale = locale
            self.liveRecognitionLocale = liveRecognitionLocale ?? locale
            self.sources = sources
            self.batchRecordingFactory = batchRecordingFactory
            self.batchSampleRate = batchSampleRate
            self.translateSegment = translateSegment
            self.batchScheduler = batchScheduler
        }
    }

    package struct StopResult: Equatable {
        package let sessionId: UUID
        package let finalMode: TranscriptionMode
        package let batchRecordingSucceeded: Bool
        package let batchFailureMessage: String?
        package let captureFailureMessage: String?

        package init(
            sessionId: UUID,
            finalMode: TranscriptionMode,
            batchRecordingSucceeded: Bool,
            batchFailureMessage: String? = nil,
            captureFailureMessage: String? = nil
        ) {
            self.sessionId = sessionId
            self.finalMode = finalMode
            self.batchRecordingSucceeded = batchRecordingSucceeded
            self.batchFailureMessage = batchFailureMessage
            self.captureFailureMessage = captureFailureMessage
        }
    }

    package struct ResourceCounts: Equatable {
        package let captures: Int
        package let recognizers: Int
        package let batchRecorders: Int
        package let batchSchedulers: Int

        package init(captures: Int, recognizers: Int, batchRecorders: Int, batchSchedulers: Int) {
            self.captures = captures
            self.recognizers = recognizers
            self.batchRecorders = batchRecorders
            self.batchSchedulers = batchSchedulers
        }
    }

    package struct Snapshot: Equatable {
        package let sessionId: UUID
        package let startedAt: Date
        package var plan: TranscriptionSessionPlan
        package var transcriptionLocaleIdentifier: String
        package var liveRecognitionLocaleIdentifier: String
        package var enabledSources: Set<RecordingAudioSource>

        package init(
            sessionId: UUID,
            startedAt: Date,
            plan: TranscriptionSessionPlan,
            transcriptionLocaleIdentifier: String,
            liveRecognitionLocaleIdentifier: String,
            enabledSources: Set<RecordingAudioSource>
        ) {
            self.sessionId = sessionId
            self.startedAt = startedAt
            self.plan = plan
            self.transcriptionLocaleIdentifier = transcriptionLocaleIdentifier
            self.liveRecognitionLocaleIdentifier = liveRecognitionLocaleIdentifier
            self.enabledSources = enabledSources
        }
    }

    package enum State: Equatable {
        case idle
        case prepared(Snapshot)
        case capturing(Snapshot)
        case stopping(Snapshot)
    }

    package struct PreparedSource {
        package let configuration: SourceConfiguration
        package let recognition: PreparedProgressiveRecognitionSession?

        package init(configuration: SourceConfiguration, recognition: PreparedProgressiveRecognitionSession? = nil) {
            self.configuration = configuration
            self.recognition = recognition
        }
    }

    struct Preparation {
        package let sources: [PreparedSource]
        package let transcriptionLocale: Locale

        package init(sources: [PreparedSource], transcriptionLocale: Locale) {
            self.sources = sources
            self.transcriptionLocale = transcriptionLocale
        }
    }

    package struct PendingRecognitionStart {
        package let source: RecordingAudioSource
        package let sessionId: UUID
        package var failureMessage: String?

        package init(source: RecordingAudioSource, sessionId: UUID, failureMessage: String? = nil) {
            self.source = source
            self.sessionId = sessionId
            self.failureMessage = failureMessage
        }
    }

    package struct SourceRuntime {
        package let id: UUID
        package let pipeline: AudioSourcePipeline
        package let capture: any AudioCaptureSession
        package var recognition: (any ProgressiveRecognitionSession)?
        package var batchRangeOrigin: BatchRecordingRangeOrigin?

        package init(
            id: UUID,
            pipeline: AudioSourcePipeline,
            capture: any AudioCaptureSession,
            recognition: (any ProgressiveRecognitionSession)? = nil,
            batchRangeOrigin: BatchRecordingRangeOrigin? = nil
        ) {
            self.id = id
            self.pipeline = pipeline
            self.capture = capture
            self.recognition = recognition
            self.batchRangeOrigin = batchRangeOrigin
        }
    }

    package let captureFactory: any AudioCaptureSessionFactory
    package let recognitionFactory: any ProgressiveRecognitionSessionFactory
    let recordingActivity: RecordingActivitySource?
    var recordingActivityLease: RecordingActivityLease?
    let batchRecordingFactory: (any BatchRecordingSessionFactory)?

    var state: State = .idle
    var preparation: Preparation?
    package var sourceRuntimes: [RecordingAudioSource: SourceRuntime] = [:]
    package var sourceRuntimeGenerations: [RecordingAudioSource: UUID] = [:]
    package var audioLevelDeliveryGates: [RecordingAudioSource: RecordingAudioLevelDeliveryGate] = [:]
    package var pendingRecognitionStarts: [UUID: PendingRecognitionStart] = [:]
    package var batchRecording: (any BatchRecordingSession)?
    package var batchEventTask: Task<Void, Never>?
    var batchScheduler: (any BatchTranscriptionScheduling)?
    package var onEvent: EventHandler?
    package var onRuntimeFailure: RuntimeFailureHandler?
    package var onAudioLevel: AudioLevelHandler?
    package var currentTranscriptionLocale: Locale?
    package var currentLiveRecognitionLocale: Locale?
    package var batchRuntimeFailureMessage: String?

    package init(
        captureFactory: any AudioCaptureSessionFactory = DefaultAudioCaptureSessionFactory(),
        recognitionFactory: any ProgressiveRecognitionSessionFactory = DefaultProgressiveRecognitionSessionFactory(),
        batchRecordingFactory: (any BatchRecordingSessionFactory)? = nil,
        recordingActivity: RecordingActivitySource? = nil
    ) {
        self.captureFactory = captureFactory
        self.recognitionFactory = recognitionFactory
        self.batchRecordingFactory = batchRecordingFactory
        self.recordingActivity = recordingActivity
    }

    /// permission/model/sinkを準備する。物理captureはまだ開始しない。
    package func startPrepared() async throws -> Snapshot {
        guard case let .prepared(snapshot) = state,
              let preparation else {
            throw RecordingSessionControllerError.sessionNotPrepared
        }
        state = .capturing(snapshot)

        do {
            for preparedSource in preparation.sources {
                try await startPreparedSource(
                    preparedSource,
                    locale: preparation.transcriptionLocale,
                    snapshot: snapshot
                )
            }
            await batchRecording?.freezeRequiredSources()
            guard case let .capturing(currentSnapshot) = state,
                  currentSnapshot.sessionId == snapshot.sessionId else {
                throw RecordingSessionControllerError.sessionNotActive
            }
            self.preparation = nil
            return currentSnapshot
        } catch {
            if case let .capturing(currentSnapshot) = state,
               currentSnapshot.sessionId == snapshot.sessionId {
                await cleanupActiveResources(cancelRecognition: true, deleteBatchRecording: true)
                await cleanupPreparedResources()
                resetState()
            }
            throw error
        }
    }

    /// capture → router drain → live finalize → CAF finalize の順で停止する。
    package func completeStop() {
        resetState()
    }

    package func abort() async {
        await cleanupActiveResources(cancelRecognition: true, deleteBatchRecording: true)
        await cleanupPreparedResources()
        resetState()
    }

    package func snapshot() -> Snapshot? {
        switch state {
        case .idle:
            nil
        case let .prepared(snapshot), let .capturing(snapshot), let .stopping(snapshot):
            snapshot
        }
    }

    package func resourceCounts() -> ResourceCounts {
        let preparedRecognizerCount = preparation?.sources.count(where: { $0.recognition != nil }) ?? 0
        return ResourceCounts(
            captures: sourceRuntimes.count,
            recognizers: sourceRuntimes.values.count(where: { $0.recognition != nil }) + preparedRecognizerCount,
            batchRecorders: batchRecording == nil ? 0 : sourceRuntimes.count,
            batchSchedulers: batchScheduler == nil ? 0 : 1
        )
    }

    func cleanupPreparedResources() async {
        if let preparation {
            for preparedSource in preparation.sources {
                await preparedSource.recognition?.session.cancel()
            }
        }
        preparation = nil
        await batchRecording?.cancelPreservingAudio()
        batchRecording = nil
    }

    private func resetState() {
        recordingActivityLease = nil
        invalidateAllAudioLevelDeliveries()
        batchEventTask?.cancel()
        batchEventTask = nil
        preparation = nil
        sourceRuntimes.removeAll()
        sourceRuntimeGenerations.removeAll()
        pendingRecognitionStarts.removeAll()
        batchRecording = nil
        batchScheduler = nil
        onEvent = nil
        onRuntimeFailure = nil
        onAudioLevel = nil
        currentTranscriptionLocale = nil
        currentLiveRecognitionLocale = nil
        batchRuntimeFailureMessage = nil
        state = .idle
    }

    func startBatchEventMonitoring() {
        guard let batchRecording else { return }
        batchEventTask?.cancel()
        batchEventTask = Task { [weak self, events = batchRecording.events] in
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handleBatchRecordingEvent(event)
            }
        }
    }

    private func handleBatchRecordingEvent(_ event: BatchRecordingEvent) async {
        switch event {
        case let .finalizationDelayed(source):
            await onRuntimeFailure?(source, L10n.recordingAudioFinalizationDelayed, false)
        case .finalizationRecovered:
            break
        case let .failed(source, error):
            let durableOffset = await batchRecording?.fullyDurableThroughOffsetSeconds() ?? 0
            let durableDate = snapshot()?.startedAt.addingTimeInterval(durableOffset) ?? .now
            let message = L10n.recordingAudioStoppedWithDurableTime(
                reason: error.localizedDescription,
                durableTime: durableDate.formatted(date: .omitted, time: .standard)
            )
            batchRuntimeFailureMessage = batchRuntimeFailureMessage ?? message
            await onRuntimeFailure?(source, message, true)
        }
    }

    package func transition(to newState: State) {
        state = newState
    }

    static func uniqueSortedConfigurations(
        _ configurations: [SourceConfiguration]
    ) -> [SourceConfiguration] {
        var seen: Set<RecordingAudioSource> = []
        return configurations
            .sorted { $0.source.rawValue < $1.source.rawValue }
            .filter { seen.insert($0.source).inserted }
    }

    package static func sortedSources(_ sources: some Sequence<RecordingAudioSource>) -> [RecordingAudioSource] {
        sources.sorted { $0.rawValue < $1.rawValue }
    }
}
