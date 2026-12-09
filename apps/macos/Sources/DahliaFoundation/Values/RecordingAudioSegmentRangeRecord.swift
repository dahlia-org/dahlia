import Foundation

/// A locale range whose frame coordinates are local to one physical segment.
package struct RecordingAudioSegmentRangeRecord: Codable, Equatable, Sendable {
    package var id: UUID
    package var audioSegmentId: UUID
    package var startFrame: Int64
    package var frameCount: Int64?
    package var sessionOffsetSeconds: TimeInterval
    package var localeIdentifier: String
    package var createdAt: Date
    package var updatedAt: Date

    package init(
        id: UUID,
        audioSegmentId: UUID,
        startFrame: Int64,
        frameCount: Int64? = nil,
        sessionOffsetSeconds: TimeInterval,
        localeIdentifier: String,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.audioSegmentId = audioSegmentId
        self.startFrame = startFrame
        self.frameCount = frameCount
        self.sessionOffsetSeconds = sessionOffsetSeconds
        self.localeIdentifier = localeIdentifier
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
