@preconcurrency import AVFoundation
import CoreMedia
import DahliaFoundation

/// 物理 capture から生成された、セッション時刻付きの不変オーディオチャンク。
/// 同じインスタンスを batch writer と progressive recognizer へ fan-out する。
package struct CapturedAudioChunk {
    package let source: RecordingAudioSource
    package let buffer: AVAudioPCMBuffer
    package let sessionRelativeStartTime: CMTime

    package var sessionRelativeStartSeconds: TimeInterval {
        sessionRelativeStartTime.seconds
    }

    package init(source: RecordingAudioSource, buffer: AVAudioPCMBuffer, sessionRelativeStartTime: CMTime) {
        self.source = source
        self.buffer = buffer
        self.sessionRelativeStartTime = sessionRelativeStartTime
    }

}
