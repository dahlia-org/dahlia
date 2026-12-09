import Foundation

/// 表示用の録音セッション情報。
package struct RecordingSessionTimeline: Identifiable, Equatable, Sendable {
    package let id: UUID
    package let startedAt: Date
    package var endedAt: Date?
    package var offsetSeconds: TimeInterval

    package init(
        id: UUID,
        startedAt: Date,
        endedAt: Date? = nil,
        offsetSeconds: TimeInterval
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.offsetSeconds = offsetSeconds
    }
}
