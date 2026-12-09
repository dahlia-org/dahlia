@preconcurrency import AVFoundation
import CoreAudio
import CoreMedia
import DahliaFoundation
import os

/// 有効な音源ごとに1つだけ作られ、物理 capture と consumer の分配境界を保持する。
package final class AudioSourcePipeline: Sendable {
    private struct ClockState {
        package var nextFrame: Int64 = 0
        package var sessionRelativeOrigin: CMTime

        package init(nextFrame: Int64 = 0, sessionRelativeOrigin: CMTime) {
            self.nextFrame = nextFrame
            self.sessionRelativeOrigin = sessionRelativeOrigin
        }
    }

    package let source: RecordingAudioSource
    package let router: AudioFrameRouter
    package let captureFormat: AVAudioFormat
    package let captureDeviceID: AudioDeviceID?
    package let forcesEchoCancellationForExternalMicrophone: Bool
    private let clockState: OSAllocatedUnfairLock<ClockState>
    private let sampleRateTimescale: CMTimeScale

    package var sessionRelativeOriginSeconds: TimeInterval {
        clockState.withLock { $0.sessionRelativeOrigin.seconds }
    }

    package init(
        source: RecordingAudioSource,
        router: AudioFrameRouter = AudioFrameRouter(),
        captureFormat: AVAudioFormat,
        captureDeviceID: AudioDeviceID? = nil,
        forcesEchoCancellationForExternalMicrophone: Bool = false,
        sessionRelativeOrigin: CMTime = .zero
    ) {
        self.source = source
        self.router = router
        self.captureFormat = captureFormat
        self.captureDeviceID = captureDeviceID
        self.forcesEchoCancellationForExternalMicrophone = forcesEchoCancellationForExternalMicrophone
        clockState = OSAllocatedUnfairLock(initialState: ClockState(sessionRelativeOrigin: sessionRelativeOrigin))
        sampleRateTimescale = CMTimeScale(captureFormat.sampleRate.rounded())
    }

    /// capture開始前に、先頭フレームのセッション相対時刻を確定する。
    package func setSessionRelativeOrigin(seconds: TimeInterval) {
        clockState.withLock { state in
            guard state.nextFrame == 0 else { return }
            state.sessionRelativeOrigin = CMTime(seconds: max(0, seconds), preferredTimescale: 1_000_000)
        }
    }

    /// capture callback ごとに呼び出し、同一音源内で単調増加するセッション相対時刻を付与する。
    package func capture(_ buffer: AVAudioPCMBuffer) -> CapturedAudioChunk {
        clockState.withLock { state in
            let frameOffset = CMTime(value: state.nextFrame, timescale: sampleRateTimescale)
            let chunk = CapturedAudioChunk(
                source: source,
                buffer: buffer,
                sessionRelativeStartTime: CMTimeAdd(state.sessionRelativeOrigin, frameOffset)
            )
            state.nextFrame += Int64(buffer.frameLength)
            return chunk
        }
    }
}
