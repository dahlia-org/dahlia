@preconcurrency import AVFoundation
@preconcurrency import CoreMedia
import DahliaFoundation

extension CoreAudioMicrophoneManager {
    package func recordEchoCancellationConfiguration(latency: TimeInterval, format: AVAudioFormat) {
        guard let captureID = lifecycleState.withLock({ $0.diagnosticCaptureID }) else { return }
        MicrophoneCaptureDiagnostics.shared.record(
            captureID: captureID,
            stage: .echoCancellationConfigured,
            inputClientFormat: format.diagnosticDescription,
            detail: "backend=WebRTC-AEC3 latencyMilliseconds="
                + (latency * 1000).formatted(.number.precision(.fractionLength(1)))
                + " systemAudioReference=true"
        )
    }

    package func recordEchoCancellationMetrics(_ statistics: WebRTCAEC3Statistics) {
        guard let captureID = lifecycleState.withLock({ $0.diagnosticCaptureID }) else { return }
        let erle = statistics.echoReturnLossEnhancement?.formatted(
            .number.precision(.fractionLength(1))
        ) ?? "unavailable"
        let delay = statistics.delayMilliseconds?.formatted() ?? "unavailable"
        let likelihood = statistics.residualEchoLikelihood?.formatted(
            .number.precision(.fractionLength(3))
        ) ?? "unavailable"
        let streamDelayHint = statistics.streamDelayHintMilliseconds?.formatted() ?? "unavailable"
        let presentationDelta = Self.formattedMilliseconds(statistics.presentationTimeDeltaMilliseconds)
        let referenceLatency = Self.formattedMilliseconds(statistics.referenceCallbackLatencyMilliseconds)
        let captureLatency = Self.formattedMilliseconds(statistics.captureCallbackLatencyMilliseconds)
        let renderLead = Self.formattedMilliseconds(statistics.renderFrameLeadMilliseconds)
        MicrophoneCaptureDiagnostics.shared.record(
            captureID: captureID,
            stage: .echoCancellationMetrics,
            detail: "ERLE=\(erle)dB delay=\(delay)ms residualEchoLikelihood=\(likelihood) "
                + "referenceBuffers=\(statistics.referenceBufferCount) "
                + "referenceFrames=\(statistics.referenceFrameCount) "
                + "captureFrames=\(statistics.captureFrameCount) "
                + "captureWithoutAlignedReferenceFrames=\(statistics.captureWithoutReferenceFrameCount) "
                + "streamDelayHint=\(streamDelayHint)ms ptsDelta=\(presentationDelta) "
                + "referenceCallbackLatency=\(referenceLatency) captureCallbackLatency=\(captureLatency) "
                + "renderFrameLead=\(renderLead)"
        )
    }

    private static func formattedMilliseconds(_ value: Double?) -> String {
        guard let value else { return "unavailable" }
        return value.formatted(.number.precision(.fractionLength(1))) + "ms"
    }

    func processMicrophone(_ audio: HostTimedAudioBuffer) {
        let result = microphoneConversionState.withLock { state in
            Self.convert(audio.buffer, state: &state)
        }

        if let error = result.error {
            reportMicrophoneFailure(error)
            return
        }
        if let firstFormat = result.firstFormatDescription,
           let captureID = lifecycleState.withLock({ $0.diagnosticCaptureID }) {
            MicrophoneCaptureDiagnostics.shared.record(
                captureID: captureID,
                stage: .firstAudioBufferReceived,
                inputHardwareFormat: firstFormat,
                inputClientFormat: result.buffer?.format.diagnosticDescription,
                detail: "backend=CoreAudio-AUHAL stream=microphone "
                    + Self.timingDescription(
                        presentationTimeStamp: audio.presentationTimeStamp,
                        receivedHostTime: audio.receivedHostTime
                    )
            )
        }
        if let outputBuffer = result.buffer {
            onAudioBuffer?(HostTimedAudioBuffer(
                buffer: outputBuffer,
                presentationTimeStamp: audio.presentationTimeStamp,
                receivedHostTime: audio.receivedHostTime
            ))
        }
    }

    func processSystemAudio(_ audio: HostTimedAudioBuffer) {
        let result = systemAudioConversionState.withLock { state in
            Self.convert(audio.buffer, state: &state)
        }
        if let error = result.error {
            onSystemAudioFailure?(error)
            return
        }
        if let firstFormat = result.firstFormatDescription,
           let captureID = lifecycleState.withLock({ $0.diagnosticCaptureID }) {
            MicrophoneCaptureDiagnostics.shared.record(
                captureID: captureID,
                stage: .firstSystemAudioBufferReceived,
                inputHardwareFormat: firstFormat,
                inputClientFormat: result.buffer?.format.diagnosticDescription,
                detail: "backend=CoreAudio-ProcessTap stream=systemAudioReference "
                    + Self.timingDescription(
                        presentationTimeStamp: audio.presentationTimeStamp,
                        receivedHostTime: audio.receivedHostTime
                    )
            )
        }
        if let outputBuffer = result.buffer {
            onSystemAudioBuffer?(HostTimedAudioBuffer(
                buffer: outputBuffer,
                presentationTimeStamp: audio.presentationTimeStamp,
                receivedHostTime: audio.receivedHostTime
            ))
        }
    }

    private static func timingDescription(
        presentationTimeStamp: CMTime,
        receivedHostTime: CMTime
    ) -> String {
        let presentationSeconds = presentationTimeStamp.seconds.formatted(
            .number.precision(.fractionLength(6))
        )
        let receivedSeconds = receivedHostTime.seconds.formatted(
            .number.precision(.fractionLength(6))
        )
        return "pts=\(presentationSeconds)s receivedHostTime=\(receivedSeconds)s"
    }

    private static func convert(
        _ inputBuffer: AVAudioPCMBuffer,
        state: inout ConversionState
    ) -> ConversionResult {
        guard let targetFormat = state.targetFormat else {
            return ConversionResult(buffer: nil, firstFormatDescription: nil, error: nil)
        }
        guard inputBuffer.frameLength > 0 else {
            return ConversionResult(buffer: nil, firstFormatDescription: nil, error: nil)
        }

        let outputBuffer: AVAudioPCMBuffer
        if inputBuffer.format == targetFormat {
            outputBuffer = inputBuffer
        } else {
            if state.sourceFormat != inputBuffer.format {
                guard let converter = AudioConverter.makeConverter(from: inputBuffer.format, to: targetFormat) else {
                    return ConversionResult(
                        buffer: nil,
                        firstFormatDescription: nil,
                        error: AudioCaptureError.converterCreationFailed
                    )
                }
                converter.sampleRateConverterQuality = AVAudioQuality.medium.rawValue
                state.sourceFormat = inputBuffer.format
                state.converter = converter
            }
            guard let converter = state.converter,
                  let converted = AudioConverter.convert(inputBuffer, to: targetFormat, using: converter) else {
                return ConversionResult(
                    buffer: nil,
                    firstFormatDescription: nil,
                    error: AudioCaptureError.converterCreationFailed
                )
            }
            outputBuffer = converted
        }

        let firstFormat = state.didReceiveFirstBuffer ? nil : inputBuffer.format.diagnosticDescription
        state.didReceiveFirstBuffer = true
        return ConversionResult(buffer: outputBuffer, firstFormatDescription: firstFormat, error: nil)
    }
}
