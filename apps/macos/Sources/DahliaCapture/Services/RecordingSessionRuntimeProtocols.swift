@preconcurrency import AVFoundation
import DahliaFoundation
import Foundation

package typealias AudioCaptureUnexpectedStopHandler = @Sendable (Error?) -> Void
package typealias AudioCaptureWarningHandler = @Sendable (Error) -> Void
package typealias ProgressiveTranscriptionEventHandler = @Sendable (TranscriptionEvent) async -> Void
package typealias ProgressiveSegmentTranslationHandler = @Sendable (TranscriptSegment) async -> String?

/// 1音源につき1つだけ生成される、物理 capture の実行単位。
package protocol AudioCaptureSession: Sendable {
    func start() async throws
    func stop() async throws
}

/// 実デバイス capture とテスト用 fake を差し替えるための生成境界。
package protocol AudioCaptureSessionFactory: Sendable {
    func requestPermission(for source: RecordingAudioSource) async throws

    func makeSession(
        for pipeline: AudioSourcePipeline,
        onWarning: @escaping AudioCaptureWarningHandler,
        onUnexpectedStop: @escaping AudioCaptureUnexpectedStopHandler
    ) -> any AudioCaptureSession
}

/// SpeechTranscriberService と AudioBufferBridge を1つの認識処理として扱う実行単位。
package protocol ProgressiveRecognitionSession: Sendable {
    var pipelineID: UUID { get }
    var liveConsumer: AudioFrameRouter.LiveConsumer { get }

    func start(
        recordingStartTime: Date,
        recordingSessionId: UUID,
        onEvent: @escaping ProgressiveTranscriptionEventHandler
    ) async throws

    /// router を drain した後、入力を閉じて最終結果まで処理する。finalize に失敗した場合は送出する。
    func finish() async throws

    /// 一時字幕の切り離しや abort 時に、残りの入力を破棄する。
    func cancel() async
}

/// progressive recognizer のモデル準備と session 生成を差し替える境界。
package protocol ProgressiveRecognitionSessionFactory: Sendable {
    func prepareModel(locale: Locale) async throws

    func prepareSession(
        locale: Locale,
        source: RecordingAudioSource,
        sourceFormat: AVAudioFormat?,
        bufferingMode: AudioBufferBridge.BufferingMode,
        translateSegment: ProgressiveSegmentTranslationHandler?
    ) async throws -> PreparedProgressiveRecognitionSession
}

/// 音源別CAFとlocale rangeを管理するバッチ録音の実行単位。
package protocol BatchRecordingSession: AnyObject, Sendable {
    var targetFormat: AVAudioFormat { get }
    var events: AsyncStream<BatchRecordingEvent> { get }

    func freezeRequiredSources() async
    func beginRangeConsumer(
        source: RecordingAudioSource,
        locale: Locale,
        at date: Date,
        continuingFromActiveRange: Bool
    ) async throws -> BatchRecordingConsumerAttachment
    func rotateRanges(
        _ origins: [BatchRecordingRangeOrigin],
        locale: Locale
    ) async throws -> [RecordingAudioSource: BatchRecordingRangeOrigin]
    func endRangeForReconfiguration(source: RecordingAudioSource) async throws
    func finish() async throws
    func cancelPreservingAudio() async
    func fullyDurableThroughOffsetSeconds() async -> TimeInterval
}

package extension BatchRecordingSession {
    var events: AsyncStream<BatchRecordingEvent> {
        AsyncStream { $0.finish() }
    }

    func freezeRequiredSources() async {}

    func fullyDurableThroughOffsetSeconds() async -> TimeInterval { 0 }
}

/// バッチ録音の実装を、DBや保存先を含めて生成する境界。
package protocol BatchRecordingSessionFactory: Sendable {
    func makeSession(
        recordingSessionId: UUID,
        recordingStartTime: Date,
        sampleRate: Double
    ) throws -> any BatchRecordingSession
}

/// バッチ文字起こしのqueue実装をcontrollerから注入可能にする境界。
package protocol BatchTranscriptionScheduling: Sendable {
    func enqueue(sessionId: UUID) async
    func recordRecordingFailure(sessionId: UUID, message: String) async
}
