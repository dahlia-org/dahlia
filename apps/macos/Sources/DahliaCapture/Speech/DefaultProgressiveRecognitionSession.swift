import DahliaFoundation
import Foundation

/// SpeechTranscriberServiceとAudioBufferBridgeを同一ライフサイクルで扱うadapter。
package actor DefaultProgressiveRecognitionSession: ProgressiveRecognitionSession {
    package nonisolated let pipelineID: UUID
    package nonisolated let liveConsumer: AudioFrameRouter.LiveConsumer

    private let service: SpeechTranscriberService
    private let bridge: AudioBufferBridge

    package init(service: SpeechTranscriberService, bridge: AudioBufferBridge) {
        pipelineID = service.pipelineID
        liveConsumer = { [bridge] chunk in
            bridge.append(chunk)
        }
        self.service = service
        self.bridge = bridge
    }

    package func start(
        recordingStartTime: Date,
        recordingSessionId: UUID,
        onEvent: @escaping ProgressiveTranscriptionEventHandler
    ) async throws {
        try await service.startStreaming(
            bridge: bridge,
            recordingStartTime: recordingStartTime,
            recordingSessionId: recordingSessionId,
            onEvent: onEvent
        )
    }

    package func finish() async throws {
        bridge.finish()
        try await service.stopStreaming()
    }

    package func cancel() async {
        bridge.finish()
        await service.cancel()
    }
}
