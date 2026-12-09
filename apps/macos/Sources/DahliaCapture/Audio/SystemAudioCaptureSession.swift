import DahliaFoundation

/// ScreenCaptureKit captureをAudioSourcePipelineへ接続するadapter。
package actor SystemAudioCaptureSession: AudioCaptureSession {
    private let manager: SystemAudioCaptureManager
    private let pipeline: AudioSourcePipeline

    package init(
        pipeline: AudioSourcePipeline,
        onUnexpectedStop: @escaping AudioCaptureUnexpectedStopHandler
    ) {
        self.pipeline = pipeline
        self.manager = SystemAudioCaptureManager(
            onAudioBuffer: { [pipeline] buffer in
                pipeline.router.route(pipeline.capture(buffer))
            },
            onStreamStopped: { error in
                onUnexpectedStop(error)
            }
        )
    }

    package func start() async throws {
        try await manager.startCapture(targetFormat: pipeline.captureFormat)
    }

    package func stop() async throws {
        try await manager.stopCaptureAndWait()
    }
}
