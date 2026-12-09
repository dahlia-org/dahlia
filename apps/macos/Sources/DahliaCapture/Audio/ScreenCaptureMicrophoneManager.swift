@preconcurrency import AVFoundation
@preconcurrency import CoreMedia
import DahliaFoundation
import os
@preconcurrency import ScreenCaptureKit

package struct ScreenCaptureAudioBuffer: @unchecked Sendable {
    package let buffer: AVAudioPCMBuffer
    package let presentationTimeStamp: CMTime
    package let receivedHostTime: CMTime

    package var endPresentationTimeStamp: CMTime {
        presentationTimeStamp + CMTime(
            value: CMTimeValue(buffer.frameLength),
            timescale: CMTimeScale(buffer.format.sampleRate.rounded())
        )
    }

    package init(buffer: AVAudioPCMBuffer, presentationTimeStamp: CMTime, receivedHostTime: CMTime) {
        self.buffer = buffer
        self.presentationTimeStamp = presentationTimeStamp
        self.receivedHostTime = receivedHostTime
    }

}

/// ScreenCaptureKit の microphone output から、AVAudioEngine を開かずにマイク PCM を取得する。
package final class ScreenCaptureMicrophoneManager: NSObject, @unchecked Sendable {
    private static let logger = AppLogger(category: "ScreenCaptureMicrophone")

    private struct HandlerState {
        package var audioBuffer: (@Sendable (ScreenCaptureAudioBuffer) -> Void)?
        package var systemAudioBuffer: (@Sendable (ScreenCaptureAudioBuffer) -> Void)?
        package var systemAudioFailure: (@Sendable (Error) -> Void)?
        package var unexpectedStop: (@Sendable (Error?) -> Void)?

        package init(
            audioBuffer: (@Sendable (ScreenCaptureAudioBuffer) -> Void)? = nil,
            systemAudioBuffer: (@Sendable (ScreenCaptureAudioBuffer) -> Void)? = nil,
            systemAudioFailure: (@Sendable (Error) -> Void)? = nil,
            unexpectedStop: (@Sendable (Error?) -> Void)? = nil
        ) {
            self.audioBuffer = audioBuffer
            self.systemAudioBuffer = systemAudioBuffer
            self.systemAudioFailure = systemAudioFailure
            self.unexpectedStop = unexpectedStop
        }
    }

    struct ConversionResult {
        package let buffer: AVAudioPCMBuffer?
        package let firstFormatDescription: String?
        package let error: Error?

        package init(buffer: AVAudioPCMBuffer? = nil, firstFormatDescription: String? = nil, error: Error? = nil) {
            self.buffer = buffer
            self.firstFormatDescription = firstFormatDescription
            self.error = error
        }
    }

    struct ConversionState {
        package var targetFormat: AVAudioFormat?
        package var sourceFormat: AVAudioFormat?
        package var converter: AVAudioConverter?
        package var lastFormatDescription: CMFormatDescription?
        package var didReceiveFirstBuffer = false

        package init(
            targetFormat: AVAudioFormat? = nil,
            sourceFormat: AVAudioFormat? = nil,
            converter: AVAudioConverter? = nil,
            lastFormatDescription: CMFormatDescription? = nil,
            didReceiveFirstBuffer: Bool = false
        ) {
            self.targetFormat = targetFormat
            self.sourceFormat = sourceFormat
            self.converter = converter
            self.lastFormatDescription = lastFormatDescription
            self.didReceiveFirstBuffer = didReceiveFirstBuffer
        }
    }

    struct LifecycleState: @unchecked Sendable {
        package var stream: SCStream?
        package var configuration: SCStreamConfiguration?
        package var requestedStop = false
        package var didReportMicrophoneFailure = false
        package var diagnosticCaptureID: UUID?

        package init(
            stream: SCStream? = nil,
            configuration: SCStreamConfiguration? = nil,
            requestedStop: Bool = false,
            didReportMicrophoneFailure: Bool = false,
            diagnosticCaptureID: UUID? = nil
        ) {
            self.stream = stream
            self.configuration = configuration
            self.requestedStop = requestedStop
            self.didReportMicrophoneFailure = didReportMicrophoneFailure
            self.diagnosticCaptureID = diagnosticCaptureID
        }
    }

    private let audioQueue = DispatchQueue(label: "com.dahlia.microphone-capture.screencapturekit", qos: .userInitiated)
    private let handlerState = OSAllocatedUnfairLock(initialState: HandlerState())
    let microphoneConversionState = OSAllocatedUnfairLock(initialState: ConversionState())
    let systemAudioConversionState = OSAllocatedUnfairLock(initialState: ConversionState())
    let lifecycleState = OSAllocatedUnfairLock(initialState: LifecycleState())

    package var onAudioBuffer: (@Sendable (ScreenCaptureAudioBuffer) -> Void)? {
        get { handlerState.withLock { $0.audioBuffer } }
        set { handlerState.withLock { $0.audioBuffer = newValue } }
    }

    package var onUnexpectedStop: (@Sendable (Error?) -> Void)? {
        get { handlerState.withLock { $0.unexpectedStop } }
        set { handlerState.withLock { $0.unexpectedStop = newValue } }
    }

    package var onSystemAudioBuffer: (@Sendable (ScreenCaptureAudioBuffer) -> Void)? {
        get { handlerState.withLock { $0.systemAudioBuffer } }
        set { handlerState.withLock { $0.systemAudioBuffer = newValue } }
    }

    package var onSystemAudioFailure: (@Sendable (Error) -> Void)? {
        get { handlerState.withLock { $0.systemAudioFailure } }
        set { handlerState.withLock { $0.systemAudioFailure = newValue } }
    }

    package func startCapture(
        targetFormat: AVAudioFormat,
        selectedDeviceID: AudioDeviceID?,
        defaultDeviceID: AudioDeviceID?,
        activeDeviceID: AudioDeviceID,
        path: MicrophoneDiagnosticCapturePath,
        context: MicrophoneCaptureContext = .audioTest
    ) async throws -> AudioCaptureStartInfo {
        guard let microphoneUID = AudioCaptureManager.deviceUID(for: activeDeviceID) else {
            throw AudioCaptureError.microphoneDeviceUnavailable
        }

        let content = try await Self.shareableContent()
        guard let display = content.displays.first else {
            throw SystemAudioCaptureError.noDisplayFound
        }

        let capturesSystemAudio = path == .screenCaptureEchoCancellation
        let (filter, configuration) = Self.streamConfiguration(
            content: content,
            display: display,
            microphoneUID: microphoneUID,
            targetFormat: targetFormat,
            capturesSystemAudio: capturesSystemAudio
        )

        let diagnosticCaptureID = beginCaptureDiagnostics(
            context: context,
            selectedDeviceID: selectedDeviceID,
            defaultDeviceID: defaultDeviceID,
            activeDeviceID: activeDeviceID,
            targetFormat: targetFormat,
            path: path
        )

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        do {
            if capturesSystemAudio {
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
            }
            try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: audioQueue)
            microphoneConversionState.withLock { state in
                state = ConversionState(targetFormat: targetFormat)
            }
            systemAudioConversionState.withLock { state in
                state = ConversionState(targetFormat: capturesSystemAudio ? targetFormat : nil)
            }
            lifecycleState.withLock { state in
                state.stream = stream
                state.configuration = configuration
                state.requestedStop = false
                state.didReportMicrophoneFailure = false
                state.diagnosticCaptureID = diagnosticCaptureID
            }
            try await stream.startCapture()
        } catch {
            let shouldStop = lifecycleState.withLock { state in
                guard state.stream === stream else { return false }
                state.requestedStop = true
                state.stream = nil
                return true
            }
            if shouldStop {
                try? await stream.stopCapture()
            }
            await drainAudioQueue()
            clearCaptureState()
            MicrophoneCaptureDiagnostics.shared.record(
                captureID: diagnosticCaptureID,
                stage: .attemptFailed,
                detail: error.localizedDescription
            )
            throw error
        }

        MicrophoneCaptureDiagnostics.shared.record(
            captureID: diagnosticCaptureID,
            stage: .screenCaptureKitConfigured,
            activeDeviceID: activeDeviceID,
            activeDeviceName: AudioCaptureManager.deviceName(for: activeDeviceID),
            targetFormat: targetFormat.diagnosticDescription,
            detail: "microphoneUIDConfigured=true systemAudioReference=\(capturesSystemAudio)"
        )
        Self.logger.notice("ScreenCaptureKit microphone capture started; path=\(path.rawValue)")

        let hardwareDescription = AudioCaptureManager.deviceName(for: activeDeviceID) ?? "System default microphone"
        return AudioCaptureStartInfo(
            hardwareFormatDescription: hardwareDescription,
            sourceFormatDescription: "ScreenCaptureKit native microphone format",
            targetFormatDescription: targetFormat.diagnosticDescription,
            capturePath: path
        )
    }

    package func stopCaptureAndWait() async {
        let capture = lifecycleState.withLock { state -> (stream: SCStream?, captureID: UUID?) in
            state.requestedStop = true
            let capture = (state.stream, state.diagnosticCaptureID)
            state.stream = nil
            return capture
        }
        if let stream = capture.stream {
            try? await stream.stopCapture()
        }
        await drainAudioQueue()
        if let captureID = capture.captureID {
            MicrophoneCaptureDiagnostics.shared.record(
                captureID: captureID,
                stage: .captureStopped,
                detail: "reason=requested"
            )
        }
        clearCaptureState()
    }

    package func disableSystemAudioCapture() {
        systemAudioConversionState.withLock { state in
            state = ConversionState()
        }
        guard let capture = lifecycleState.withLock({ state -> (
            stream: SCStream,
            configuration: SCStreamConfiguration
        )? in
            guard let stream = state.stream,
                  let configuration = state.configuration,
                  configuration.capturesAudio else { return nil }
            configuration.capturesAudio = false
            return (stream, configuration)
        }) else { return }

        try? capture.stream.removeStreamOutput(self, type: .audio)
        Task { [weak self] in
            do {
                try await capture.stream.updateConfiguration(capture.configuration)
            } catch {
                Self.logger.error(
                    "Failed to disable system audio after AEC bypass \(AppLogger.fields(error))"
                )
                self?.systemAudioConversionState.withLock { $0 = ConversionState() }
            }
        }
    }

    func reportMicrophoneFailure(_ error: Error) {
        let shouldReport = lifecycleState.withLock { state in
            guard !state.requestedStop, !state.didReportMicrophoneFailure else { return false }
            state.didReportMicrophoneFailure = true
            return true
        }
        if shouldReport {
            onUnexpectedStop?(error)
        }
    }

    private func clearCaptureState() {
        microphoneConversionState.withLock { $0 = ConversionState() }
        systemAudioConversionState.withLock { $0 = ConversionState() }
        lifecycleState.withLock { state in
            state.stream = nil
            state.configuration = nil
            state.diagnosticCaptureID = nil
        }
    }

    private func drainAudioQueue() async {
        await withCheckedContinuation { continuation in
            audioQueue.async {
                continuation.resume()
            }
        }
    }
}

struct UncheckedSampleBuffer: @unchecked Sendable {
    package let value: CMSampleBuffer

    package init(value: CMSampleBuffer) {
        self.value = value
    }
}

extension ScreenCaptureMicrophoneManager: SCStreamOutput {
    package func stream(_: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        let receivedHostTime = CMClockGetTime(CMClockGetHostTimeClock())
        switch type {
        case .microphone:
            processMicrophone(sampleBuffer, receivedHostTime: receivedHostTime)
        case .audio:
            processSystemAudio(sampleBuffer, receivedHostTime: receivedHostTime)
        default:
            break
        }
    }
}

extension ScreenCaptureMicrophoneManager: SCStreamDelegate {
    package func stream(_: SCStream, didStopWithError error: any Error) {
        let stop = lifecycleState.withLock { state -> (requested: Bool, captureID: UUID?) in
            let stop = (state.requestedStop, state.diagnosticCaptureID)
            state.stream = nil
            return stop
        }
        guard !stop.requested else { return }
        if let captureID = stop.captureID {
            MicrophoneCaptureDiagnostics.shared.record(
                captureID: captureID,
                stage: .unexpectedStop,
                detail: error.localizedDescription
            )
        }
        clearCaptureState()
        onUnexpectedStop?(error)
    }

    private static func streamConfiguration(
        content: SCShareableContent, display: SCDisplay, microphoneUID: String, targetFormat: AVAudioFormat, capturesSystemAudio: Bool
    ) -> (SCContentFilter, SCStreamConfiguration) {
        let bundleID = Bundle.main.bundleIdentifier
        let ownWindows = content.windows.filter { $0.owningApplication?.bundleIdentifier == bundleID }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = capturesSystemAudio
        configuration.excludesCurrentProcessAudio = true
        if capturesSystemAudio {
            configuration.sampleRate = Int(targetFormat.sampleRate)
            configuration.channelCount = Int(targetFormat.channelCount)
        }
        configuration.captureMicrophone = true
        configuration.microphoneCaptureDeviceID = microphoneUID
        configuration.width = 2
        configuration.height = 2
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        configuration.showsCursor = false

        return (filter, configuration)
    }

    private func beginCaptureDiagnostics(
        context: MicrophoneCaptureContext,
        selectedDeviceID: AudioDeviceID?,
        defaultDeviceID: AudioDeviceID?,
        activeDeviceID: AudioDeviceID,
        targetFormat: AVAudioFormat,
        path: MicrophoneDiagnosticCapturePath
    ) -> UUID {
        MicrophoneCaptureDiagnostics.shared.beginCapture(
            context: context,
            selectedDeviceID: selectedDeviceID,
            defaultDeviceID: defaultDeviceID,
            activeDeviceID: activeDeviceID,
            activeDeviceName: AudioCaptureManager.deviceName(for: activeDeviceID),
            deviceRunningBeforeCapture: AudioCaptureManager.isDeviceRunningSomewhere(activeDeviceID),
            targetFormat: targetFormat.diagnosticDescription,
            detail: "backend=\(path.rawValue) microphoneUIDConfigured=true"
        )
    }

    private static func shareableContent() async throws -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        } catch {
            throw SystemAudioCaptureError.screenRecordingPermissionDenied
        }
    }

}
