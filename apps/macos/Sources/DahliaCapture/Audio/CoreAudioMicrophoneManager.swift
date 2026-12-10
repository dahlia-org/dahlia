@preconcurrency import AVFoundation
import CoreAudio
@preconcurrency import CoreMedia
import DahliaFoundation
import Foundation
import os

/// 入力専用 CoreAudio HAL (AUHAL) でマイクの raw PCM を取得し、
/// 必要に応じて CoreAudio Process Tap でシステム音声参照（WebRTC AEC3 用）を取得する。
///
/// VoiceProcessingIO や ScreenCaptureKit は使用せず、ハードウェアフォーマットも書き換えない。
package final class CoreAudioMicrophoneManager: @unchecked Sendable {
    private static let logger = AppLogger(category: "CoreAudioMicrophone")

    private struct HandlerState {
        var audioBuffer: (@Sendable (HostTimedAudioBuffer) -> Void)?
        var systemAudioBuffer: (@Sendable (HostTimedAudioBuffer) -> Void)?
        var systemAudioFailure: (@Sendable (Error) -> Void)?
        var unexpectedStop: (@Sendable (Error?) -> Void)?
    }

    struct ConversionResult {
        let buffer: AVAudioPCMBuffer?
        let firstFormatDescription: String?
        let error: Error?
    }

    struct ConversionState {
        var targetFormat: AVAudioFormat?
        var sourceFormat: AVAudioFormat?
        var converter: AVAudioConverter?
        var didReceiveFirstBuffer = false
    }

    struct LifecycleState: @unchecked Sendable {
        var inputUnit: CoreAudioMicrophoneInputUnit?
        var systemAudioTap: CoreAudioSystemAudioTap?
        var requestedStop = false
        var didReportMicrophoneFailure = false
        var firstMicrophoneFailure: Error?
        var diagnosticCaptureID: UUID?

        mutating func attachSystemAudioTap(_ tap: CoreAudioSystemAudioTap, to unit: CoreAudioMicrophoneInputUnit) -> Bool {
            guard !requestedStop, inputUnit === unit else { return false }
            systemAudioTap = tap
            return true
        }
    }

    private let audioQueue: DispatchQueue
    private let handlerState = OSAllocatedUnfairLock(initialState: HandlerState())
    let microphoneConversionState = OSAllocatedUnfairLock(initialState: ConversionState())
    let systemAudioConversionState = OSAllocatedUnfairLock(initialState: ConversionState())
    let lifecycleState = OSAllocatedUnfairLock(initialState: LifecycleState())

    init(audioQueue: DispatchQueue = DispatchQueue(label: "com.dahlia.microphone-capture.coreaudio", qos: .userInitiated)) {
        self.audioQueue = audioQueue
    }

    package var onAudioBuffer: (@Sendable (HostTimedAudioBuffer) -> Void)? {
        get { handlerState.withLock { $0.audioBuffer } }
        set { handlerState.withLock { $0.audioBuffer = newValue } }
    }

    package var onUnexpectedStop: (@Sendable (Error?) -> Void)? {
        get { handlerState.withLock { $0.unexpectedStop } }
        set { handlerState.withLock { $0.unexpectedStop = newValue } }
    }

    package var onSystemAudioBuffer: (@Sendable (HostTimedAudioBuffer) -> Void)? {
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
        guard AudioCaptureManager.isDeviceAlive(activeDeviceID) else {
            throw AudioCaptureError.microphoneDeviceUnavailable
        }

        let capturesSystemAudio = path == .coreAudioEchoCancellation
        let diagnosticCaptureID = beginCaptureDiagnostics(
            context: context,
            selectedDeviceID: selectedDeviceID,
            defaultDeviceID: defaultDeviceID,
            activeDeviceID: activeDeviceID,
            targetFormat: targetFormat,
            path: path
        )

        microphoneConversionState.withLock { state in
            state = ConversionState(targetFormat: targetFormat)
        }
        systemAudioConversionState.withLock { state in
            state = ConversionState(targetFormat: capturesSystemAudio ? targetFormat : nil)
        }

        let inputUnit = CoreAudioMicrophoneInputUnit(
            audioQueue: audioQueue,
            onBuffer: { [weak self] timedBuffer in
                self?.processMicrophone(timedBuffer)
            },
            onFailure: { [weak self] error in
                self?.reportMicrophoneFailure(error)
            }
        )
        lifecycleState.withLock { state in
            state.inputUnit = inputUnit
            state.systemAudioTap = nil
            state.requestedStop = false
            state.didReportMicrophoneFailure = false
            state.firstMicrophoneFailure = nil
            state.diagnosticCaptureID = diagnosticCaptureID
        }

        let startedHardwareFormat: String
        do {
            startedHardwareFormat = try await inputUnit.start(deviceID: activeDeviceID)
            if capturesSystemAudio {
                let tap = CoreAudioSystemAudioTap(
                    name: "Dahlia Microphone AEC Reference",
                    callbackQueue: audioQueue,
                    onBuffer: { [weak self] timedBuffer in
                        self?.processSystemAudio(timedBuffer)
                    },
                    onFailure: { [weak self] error in
                        self?.onSystemAudioFailure?(error)
                    }
                )
                guard lifecycleState.withLock({ $0.attachSystemAudioTap(tap, to: inputUnit) }) else {
                    throw CancellationError()
                }
                try await tap.start()
            }
        } catch {
            await cleanupFailedStart()
            MicrophoneCaptureDiagnostics.shared.record(
                captureID: diagnosticCaptureID,
                stage: .attemptFailed,
                detail: error.localizedDescription
            )
            throw error
        }

        MicrophoneCaptureDiagnostics.shared.record(
            captureID: diagnosticCaptureID,
            stage: .coreAudioConfigured,
            activeDeviceID: activeDeviceID,
            activeDeviceName: AudioCaptureManager.deviceName(for: activeDeviceID),
            inputHardwareFormat: startedHardwareFormat,
            targetFormat: targetFormat.diagnosticDescription,
            detail: "backend=CoreAudio-AUHAL systemAudioReference=\(capturesSystemAudio)"
        )
        Self.logger.notice("CoreAudio HAL microphone capture started; path=\(path.rawValue)")

        let deviceName = AudioCaptureManager.deviceName(for: activeDeviceID) ?? "System default microphone"
        return AudioCaptureStartInfo(
            hardwareFormatDescription: "\(deviceName) (\(startedHardwareFormat))",
            sourceFormatDescription: "CoreAudio HAL input-only format",
            targetFormatDescription: targetFormat.diagnosticDescription,
            capturePath: path
        )
    }

    package func stopCaptureAndWait() async throws {
        let capture = lifecycleState.withLock { state -> (
            unit: CoreAudioMicrophoneInputUnit?,
            tap: CoreAudioSystemAudioTap?,
            captureID: UUID?
        ) in
            state.requestedStop = true
            let capture = (state.inputUnit, state.systemAudioTap, state.diagnosticCaptureID)
            state.inputUnit = nil
            state.systemAudioTap = nil
            return capture
        }
        await capture.unit?.stop()
        await capture.tap?.stop()
        await drainAudioQueue()
        if let captureID = capture.captureID {
            MicrophoneCaptureDiagnostics.shared.record(
                captureID: captureID,
                stage: .captureStopped,
                detail: "reason=requested"
            )
        }
        clearCaptureState()
        if let error = lifecycleState.withLock({ $0.firstMicrophoneFailure }) {
            throw error
        }
    }

    package func disableSystemAudioCapture() {
        systemAudioConversionState.withLock { state in
            state = ConversionState()
        }
        // Retain the tap until normal stop / failed-start cleanup has awaited its serial teardown.
        let tap = lifecycleState.withLock { $0.systemAudioTap }
        guard let tap else { return }
        Task {
            await tap.stop()
        }
    }

    func reportMicrophoneFailure(_ error: Error) {
        let report = lifecycleState.withLock { state -> (shouldReport: Bool, captureID: UUID?) in
            // A requested stop suppresses notifications, not failures already incurred by capture.
            state.firstMicrophoneFailure = state.firstMicrophoneFailure ?? error
            guard !state.requestedStop, !state.didReportMicrophoneFailure else {
                return (false, nil)
            }
            state.didReportMicrophoneFailure = true
            return (true, state.diagnosticCaptureID)
        }
        guard report.shouldReport else { return }
        if let captureID = report.captureID {
            MicrophoneCaptureDiagnostics.shared.record(
                captureID: captureID,
                stage: .unexpectedStop,
                detail: error.localizedDescription
            )
        }
        onUnexpectedStop?(error)
    }

    private func cleanupFailedStart() async {
        let capture = lifecycleState.withLock { state -> (
            unit: CoreAudioMicrophoneInputUnit?,
            tap: CoreAudioSystemAudioTap?
        ) in
            state.requestedStop = true
            let capture = (state.inputUnit, state.systemAudioTap)
            state.inputUnit = nil
            state.systemAudioTap = nil
            return capture
        }
        await capture.unit?.stop()
        await capture.tap?.stop()
        await drainAudioQueue()
        clearCaptureState()
    }

    private func clearCaptureState() {
        microphoneConversionState.withLock { $0 = ConversionState() }
        systemAudioConversionState.withLock { $0 = ConversionState() }
        lifecycleState.withLock { state in
            state.inputUnit = nil
            state.systemAudioTap = nil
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
            detail: "backend=\(path.rawValue)"
        )
    }
}
