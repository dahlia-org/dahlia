@preconcurrency import AVFoundation
import DahliaCapture
import DahliaFoundation
import Foundation

/// BatchAudioRecordingSessionをrouter consumer中心のprotocolへ接続するadapter。
package final class DefaultBatchRecordingSession: BatchRecordingSession {
    package var events: AsyncStream<BatchRecordingEvent> {
        session.events
    }

    package var targetFormat: AVAudioFormat {
        session.targetFormat
    }

    private let session: BatchAudioRecordingSession

    package init(session: BatchAudioRecordingSession) {
        self.session = session
    }

    package func freezeRequiredSources() async {
        await session.freezeRequiredSources()
    }

    package func beginRangeConsumer(
        source: RecordingAudioSource,
        locale: Locale,
        at date: Date,
        continuingFromActiveRange: Bool
    ) async throws -> BatchRecordingConsumerAttachment {
        let range = try await session.beginRangeWithOrigin(
            source: source,
            locale: locale,
            at: date,
            continuingFromActiveRange: continuingFromActiveRange
        )
        return BatchRecordingConsumerAttachment(
            consumer: Self.consumer(writer: range.writer),
            origin: range.origin
        )
    }

    package func rotateRanges(
        _ origins: [BatchRecordingRangeOrigin],
        locale: Locale
    ) async throws -> [RecordingAudioSource: BatchRecordingRangeOrigin] {
        try await session.rotateRanges(
            origins,
            locale: locale
        )
    }

    package func endRangeForReconfiguration(source: RecordingAudioSource) async throws {
        try await session.endRangeForReconfiguration(source: source)
    }

    package func finish() async throws {
        try await session.finish()
    }

    package func cancelPreservingAudio() async {
        await session.cancelPreservingAudio()
    }

    package func fullyDurableThroughOffsetSeconds() async -> TimeInterval {
        await session.fullyDurableThroughOffsetSeconds()
    }

    private static func consumer(writer: SegmentedAudioSourceWriter) -> AudioFrameRouter.BatchConsumer {
        { chunk in
            writer.appendBuffer(chunk.buffer)
        }
    }
}
