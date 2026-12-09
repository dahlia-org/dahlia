@preconcurrency import AVFoundation
@preconcurrency import CoreMedia
import DahliaFoundation
import os
@preconcurrency import ScreenCaptureKit

extension ScreenCaptureMicrophoneManager {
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

    func processMicrophone(_ sampleBuffer: CMSampleBuffer, receivedHostTime: CMTime) {
        let sampleBuffer = UncheckedSampleBuffer(value: sampleBuffer)
        let presentationTimeStamp = sampleBuffer.value.presentationTimeStamp
        let result = microphoneConversionState.withLock { state in
            Self.convert(sampleBuffer.value, state: &state)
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
                detail: "backend=ScreenCaptureKit stream=microphone "
                    + Self.timingDescription(
                        presentationTimeStamp: presentationTimeStamp,
                        receivedHostTime: receivedHostTime
                    )
            )
        }
        if let outputBuffer = result.buffer {
            onAudioBuffer?(ScreenCaptureAudioBuffer(
                buffer: outputBuffer,
                presentationTimeStamp: presentationTimeStamp,
                receivedHostTime: receivedHostTime
            ))
        }
    }

    func processSystemAudio(_ sampleBuffer: CMSampleBuffer, receivedHostTime: CMTime) {
        let sampleBuffer = UncheckedSampleBuffer(value: sampleBuffer)
        let presentationTimeStamp = sampleBuffer.value.presentationTimeStamp
        let result = systemAudioConversionState.withLock { state in
            Self.convert(sampleBuffer.value, state: &state)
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
                detail: "backend=ScreenCaptureKit stream=systemAudioReference "
                    + Self.timingDescription(
                        presentationTimeStamp: presentationTimeStamp,
                        receivedHostTime: receivedHostTime
                    )
            )
        }
        if let outputBuffer = result.buffer {
            onSystemAudioBuffer?(ScreenCaptureAudioBuffer(
                buffer: outputBuffer,
                presentationTimeStamp: presentationTimeStamp,
                receivedHostTime: receivedHostTime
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
        _ sampleBuffer: CMSampleBuffer,
        state: inout ConversionState
    ) -> ConversionResult {
        guard let targetFormat = state.targetFormat else {
            return ConversionResult(buffer: nil, firstFormatDescription: nil, error: nil)
        }
        guard let formatDescription = sampleBuffer.formatDescription else {
            return ConversionResult(
                buffer: nil,
                firstFormatDescription: nil,
                error: AudioCaptureError.invalidHardwareFormat
            )
        }

        let formatChanged = state.lastFormatDescription.map {
            !CMFormatDescriptionEqual(formatDescription, otherFormatDescription: $0)
        } ?? true
        if formatChanged {
            guard let streamDescription = CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription),
                  let sourceFormat = AVAudioFormat(streamDescription: streamDescription),
                  let converter = AudioConverter.makeConverter(from: sourceFormat, to: targetFormat)
            else {
                return ConversionResult(
                    buffer: nil,
                    firstFormatDescription: nil,
                    error: AudioCaptureError.converterCreationFailed
                )
            }
            converter.sampleRateConverterQuality = AVAudioQuality.medium.rawValue
            state.lastFormatDescription = formatDescription
            state.sourceFormat = sourceFormat
            state.converter = converter
        }

        guard let sourceFormat = state.sourceFormat,
              let converter = state.converter else {
            return ConversionResult(
                buffer: nil,
                firstFormatDescription: nil,
                error: AudioCaptureError.converterCreationFailed
            )
        }
        let frameCount = AVAudioFrameCount(sampleBuffer.numSamples)
        guard frameCount > 0 else {
            return ConversionResult(buffer: nil, firstFormatDescription: nil, error: nil)
        }
        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: frameCount) else {
            return ConversionResult(
                buffer: nil,
                firstFormatDescription: nil,
                error: AudioCaptureError.converterCreationFailed
            )
        }
        inputBuffer.frameLength = frameCount
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: inputBuffer.mutableAudioBufferList
        ) == noErr,
            let outputBuffer = AudioConverter.convert(inputBuffer, to: targetFormat, using: converter)
        else {
            return ConversionResult(
                buffer: nil,
                firstFormatDescription: nil,
                error: AudioCaptureError.converterCreationFailed
            )
        }

        let firstFormat = state.didReceiveFirstBuffer ? nil : sourceFormat.diagnosticDescription
        state.didReceiveFirstBuffer = true
        return ConversionResult(buffer: outputBuffer, firstFormatDescription: firstFormat, error: nil)
    }

}
