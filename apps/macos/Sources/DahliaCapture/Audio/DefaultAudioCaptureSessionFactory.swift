import DahliaFoundation

/// macOS の実デバイス capture session を生成する default factory。
package struct DefaultAudioCaptureSessionFactory: AudioCaptureSessionFactory {
    package typealias PermissionRequest = @Sendable () async -> Bool

    private let requestMicrophonePermission: PermissionRequest
    private let requestSystemAudioPermission: PermissionRequest

    package init(
        requestMicrophonePermission: @escaping PermissionRequest = {
            await AudioCaptureManager.requestMicrophonePermission()
        },
        requestSystemAudioPermission: @escaping PermissionRequest = {
            // CoreAudio Process Tap triggers macOS's System Audio Recording permission prompt when started;
            // there is no non-intrusive preflight API and Screen Recording permission is not required for audio.
            true
        }
    ) {
        self.requestMicrophonePermission = requestMicrophonePermission
        self.requestSystemAudioPermission = requestSystemAudioPermission
    }

    package func requestPermission(for source: RecordingAudioSource) async throws {
        switch source {
        case .microphone:
            // Microphone-only recording requires only Microphone permission. If AEC reference capture
            // cannot obtain system audio later, MicrophoneAudioCaptureSession falls back to raw with warning.
            guard await requestMicrophonePermission() else {
                throw AudioCaptureError.microphonePermissionDenied
            }
        case .system:
            guard await requestSystemAudioPermission() else {
                throw SystemAudioCaptureError.systemAudioPermissionDenied
            }
        }
    }

    package func makeSession(
        for pipeline: AudioSourcePipeline,
        onWarning: @escaping AudioCaptureWarningHandler,
        onUnexpectedStop: @escaping AudioCaptureUnexpectedStopHandler
    ) -> any AudioCaptureSession {
        switch pipeline.source {
        case .microphone:
            MicrophoneAudioCaptureSession(
                pipeline: pipeline,
                onWarning: onWarning,
                onUnexpectedStop: onUnexpectedStop
            )
        case .system:
            SystemAudioCaptureSession(
                pipeline: pipeline,
                onUnexpectedStop: onUnexpectedStop
            )
        }
    }
}
