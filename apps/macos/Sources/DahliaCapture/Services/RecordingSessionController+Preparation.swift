@preconcurrency import AVFoundation
import CoreAudio
import CoreMedia
import DahliaFoundation
import Foundation

package extension RecordingSessionController {
    func prepare(
        _ request: PreparationRequest,
        onEvent: @escaping EventHandler,
        onRuntimeFailure: @escaping RuntimeFailureHandler,
        onAudioLevel: @escaping AudioLevelHandler = { _, _ in }
    ) async throws {
        guard case .idle = state else {
            throw RecordingSessionControllerError.sessionAlreadyActive
        }
        var configurations = Self.uniqueSortedConfigurations(request.sources)
        guard !configurations.isEmpty else {
            throw RecordingSessionControllerError.noAudioSource
        }

        recordingActivityLease = recordingActivity?.beginActivity()
        var preparedRecognitions: [PreparedProgressiveRecognitionSession] = []
        do {
            try await requestSourcePermissions(&configurations, onRuntimeFailure: onRuntimeFailure)

            let recognitionModelIsAvailable = try await prepareRecognitionModel(request, onRuntimeFailure: onRuntimeFailure)

            try prepareBatchRecording(request)

            let batchFormat = batchRecording?.targetFormat
            var preparedSources: [PreparedSource] = []
            for configuration in configurations {
                let recognition: PreparedProgressiveRecognitionSession?
                if recognitionModelIsAvailable {
                    do {
                        recognition = try await recognitionFactory.prepareSession(
                            locale: request.liveRecognitionLocale,
                            source: configuration.source,
                            sourceFormat: request.plan.recordsBatchAudio ? batchFormat : nil,
                            bufferingMode: request.plan.recordsBatchAudio
                                ? .lowLatency(maximumInputCount: 64)
                                : .lossless,
                            translateSegment: request.translateSegment
                        )
                        if let recognition {
                            preparedRecognitions.append(recognition)
                        }
                    } catch {
                        guard request.plan.finalMode == .batch else { throw error }
                        recognition = nil
                        await onRuntimeFailure(configuration.source, error.localizedDescription, false)
                    }
                } else {
                    recognition = nil
                }
                preparedSources.append(PreparedSource(
                    configuration: configuration,
                    recognition: recognition
                ))
            }

            let snapshot = Snapshot(
                sessionId: request.sessionId,
                startedAt: request.startedAt,
                plan: request.plan,
                transcriptionLocaleIdentifier: request.transcriptionLocale.identifier,
                liveRecognitionLocaleIdentifier: request.liveRecognitionLocale.identifier,
                enabledSources: Set(configurations.map(\.source))
            )
            preparation = Preparation(
                sources: preparedSources,
                transcriptionLocale: request.transcriptionLocale
            )
            batchScheduler = request.batchScheduler
            self.onEvent = onEvent
            self.onRuntimeFailure = onRuntimeFailure
            self.onAudioLevel = onAudioLevel
            currentTranscriptionLocale = request.transcriptionLocale
            currentLiveRecognitionLocale = request.liveRecognitionLocale
            state = .prepared(snapshot)
            startBatchEventMonitoring()
        } catch {
            for recognition in preparedRecognitions {
                await recognition.session.cancel()
            }
            await cleanupPreparedResources()
            recordingActivityLease = nil
            throw error
        }
    }

    // persistence作成後に、consumer接続と物理capture開始を行う。

    private func requestSourcePermissions(
        _ configurations: inout [SourceConfiguration], onRuntimeFailure: RuntimeFailureHandler
    ) async throws {
        for configuration in configurations {
            do {
                try await captureFactory.requestPermission(for: configuration.source)
            } catch AudioCaptureError.microphonePermissionDenied where configurations.count > 1 {
                // The other sources still record, and the microphone shows as inactive until it is added again.
                configurations.removeAll { $0.source == configuration.source }
                await onRuntimeFailure(configuration.source, L10n.recordingWithoutMicrophonePermission, false)
            }
        }
    }

    private func prepareBatchRecording(_ request: PreparationRequest) throws {
        if request.plan.recordsBatchAudio {
            guard let batchRecordingFactory = request.batchRecordingFactory ?? batchRecordingFactory,
                  let sampleRate = request.batchSampleRate else {
                throw RecordingSessionControllerError.invalidBatchConfiguration
            }
            batchRecording = try batchRecordingFactory.makeSession(
                recordingSessionId: request.sessionId,
                recordingStartTime: request.startedAt,
                sampleRate: sampleRate
            )
        }
    }

    private func prepareRecognitionModel(_ request: PreparationRequest, onRuntimeFailure: RuntimeFailureHandler) async throws -> Bool {
        var recognitionModelIsAvailable = request.plan.requiresLiveRecognition
        if request.plan.requiresLiveRecognition {
            do {
                try await recognitionFactory.prepareModel(locale: request.liveRecognitionLocale)
            } catch {
                guard request.plan.finalMode == .batch else { throw error }
                recognitionModelIsAvailable = false
                await onRuntimeFailure(nil, error.localizedDescription, false)
            }
        }

        return recognitionModelIsAvailable
    }

}
