import DahliaCapture
import DahliaFoundation
import Foundation

extension RecordingAudioStore: RecordingSegmentRepository {
    package func createWritableSegment(
        meetingId: UUID,
        sessionId: UUID,
        source: RecordingAudioSource,
        segmentIndex: Int,
        sessionStartOffsetSeconds: TimeInterval,
        localeIdentifier: String,
        sampleRate: Double,
        channelCount: Int,
        isRequiredSource: Bool
    ) async throws -> RecordingSegmentCreation {
        let creation = try await createSegment(
            meetingId: meetingId, sessionId: sessionId, source: source, segmentIndex: segmentIndex,
            sessionStartOffsetSeconds: sessionStartOffsetSeconds, localeIdentifier: localeIdentifier,
            sampleRate: sampleRate, channelCount: channelCount, isRequiredSource: isRequiredSource
        )
        return RecordingSegmentCreation(
            id: creation.record.id, sessionStartOffsetSeconds: creation.record.sessionStartOffsetSeconds,
            partialURL: creation.partialURL
        )
    }

    package func sealWritableSegment(segmentId: UUID, sealedFrameCount: Int64, sessionEndOffsetSeconds: TimeInterval) async throws {
        try await markFinalizing(segmentId: segmentId, sealedFrameCount: sealedFrameCount, sessionEndOffsetSeconds: sessionEndOffsetSeconds)
    }

    package func finalizeWritableSegment(segmentId: UUID) async throws { _ = try await finalize(segmentId: segmentId) }
    package func failWritableSegment(segmentId: UUID, stage: String, code: String) async throws {
        try await fail(segmentId: segmentId, stage: stage, code: code)
    }

    package func endWritableSource(sessionId: UUID, source: RecordingAudioSource) async throws {
        try await markSourceEnded(sessionId: sessionId, source: source)
    }
}
