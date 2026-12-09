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

/// Builds feature state before recording observation starts; runtime ownership stays with RecordingStore.
@MainActor
package enum RecordingFeatureComposition {
    package static func makeStore(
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
    ) -> RecordingStore {
        let features = RecordingFeatureStores(
            resources: resources, settings: settings, imageLoader: imageLoader, openMainWindow: openMainWindow,
            automaticScreenshotCapture: automaticScreenshotCapture, summaryGenerationRunner: summaryGenerationRunner,
            summaryJobSleeper: summaryJobSleeper, summaryDocumentLoader: summaryDocumentLoader, telemetry: usageTelemetryReporter
        )
        return RecordingStore(
            features: features, settings: settings, liveCanvas: liveCanvas, recordingActivity: recordingActivity,
            recordingSessionController: recordingSessionController, audioHardwareQueryService: audioHardwareQueryService,
            usageTelemetryReporter: usageTelemetryReporter
        )
    }

    package static func makeStore(
        resources: ResourceLocator = .unavailable,
        settings: AppSettings = AppSettings(),
        liveCanvas: LiveCanvasCoordinator,
        summaryGenerationRunner: @escaping SummaryGenerationRunner,
        availableInputDevicesProvider: @escaping @Sendable () -> [MicrophoneDevice],
        defaultInputDeviceIDProvider: @escaping @Sendable () -> AudioDeviceID?
    ) -> RecordingStore {
        makeStore(
            resources: resources, settings: settings, liveCanvas: liveCanvas,
            audioHardwareQueryService: AudioHardwareQueryService(
                availableInputDevicesProvider: availableInputDevicesProvider,
                defaultInputDeviceIDProvider: defaultInputDeviceIDProvider
            ), summaryGenerationRunner: summaryGenerationRunner
        )
    }
}
