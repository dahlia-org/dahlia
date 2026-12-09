import DahliaFoundation
import Foundation

package struct RecordingSegmentConfiguration: Equatable {
    package let targetSegmentDuration: Duration
    package let maximumFinalizingSegmentCountPerSource: Int
    package let maximumActiveSegmentDuration: Duration
    package let maximumActiveSegmentByteCount: Int64
    package let minimumAvailableCapacity: Int64
    package let capacityCheckInterval: Duration
    package let simulatedFinalizationDelay: Duration

    package init(
        targetSegmentDuration: Duration,
        maximumFinalizingSegmentCountPerSource: Int,
        maximumActiveSegmentDuration: Duration,
        maximumActiveSegmentByteCount: Int64,
        minimumAvailableCapacity: Int64,
        capacityCheckInterval: Duration,
        simulatedFinalizationDelay: Duration = .zero
    ) {
        self.targetSegmentDuration = targetSegmentDuration
        self.maximumFinalizingSegmentCountPerSource = maximumFinalizingSegmentCountPerSource
        self.maximumActiveSegmentDuration = maximumActiveSegmentDuration
        self.maximumActiveSegmentByteCount = maximumActiveSegmentByteCount
        self.minimumAvailableCapacity = minimumAvailableCapacity
        self.capacityCheckInterval = capacityCheckInterval
        self.simulatedFinalizationDelay = simulatedFinalizationDelay
    }

    package static let production = Self(
        targetSegmentDuration: .seconds(60),
        maximumFinalizingSegmentCountPerSource: 2,
        maximumActiveSegmentDuration: .seconds(600),
        maximumActiveSegmentByteCount: 64 * 1024 * 1024,
        minimumAvailableCapacity: 1024 * 1024 * 1024,
        capacityCheckInterval: .seconds(5)
    )
}

/// The capture writer knows only the file it may write and its durable commit boundary.
package struct RecordingSegmentCreation: Sendable {
    package let id: UUID
    package let sessionStartOffsetSeconds: TimeInterval
    package let partialURL: URL

    package init(id: UUID, sessionStartOffsetSeconds: TimeInterval, partialURL: URL) {
        self.id = id
        self.sessionStartOffsetSeconds = sessionStartOffsetSeconds
        self.partialURL = partialURL
    }
}

package protocol RecordingSegmentRepository: Sendable {
    var configuration: RecordingSegmentConfiguration { get }
    func createWritableSegment(
        meetingId: UUID,
        sessionId: UUID,
        source: RecordingAudioSource,
        segmentIndex: Int,
        sessionStartOffsetSeconds: TimeInterval,
        localeIdentifier: String,
        sampleRate: Double,
        channelCount: Int,
        isRequiredSource: Bool
    ) async throws -> RecordingSegmentCreation
    func ensureAvailableCapacityIfNeeded(sessionId: UUID, source: RecordingAudioSource) async throws
    func sealWritableSegment(segmentId: UUID, sealedFrameCount: Int64, sessionEndOffsetSeconds: TimeInterval) async throws
    func finalizeWritableSegment(segmentId: UUID) async throws
    func failWritableSegment(segmentId: UUID, stage: String, code: String) async throws
    func endWritableSource(sessionId: UUID, source: RecordingAudioSource) async throws
}
