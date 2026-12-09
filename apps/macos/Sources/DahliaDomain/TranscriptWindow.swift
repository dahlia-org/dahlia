import DahliaFoundation
import Foundation

package struct TranscriptPageCursor: Equatable, Sendable {
    package let startTime: Date
    package let id: UUID

    package init(segment: TranscriptSegment) {
        self.startTime = segment.startTime
        self.id = segment.id
    }
}

package enum TranscriptPageDirection: Equatable, Sendable {
    case latest
    case earliest
    case before(TranscriptPageCursor)
    case after(TranscriptPageCursor)
    case startingAt(TranscriptPageCursor)
}

package struct TranscriptWindow: Equatable, Sendable {
    package let segments: [TranscriptSegment]
    package let hasEarlier: Bool
    package let hasLater: Bool

    package init(
        segments: [TranscriptSegment],
        hasEarlier: Bool,
        hasLater: Bool
    ) {
        self.segments = segments
        self.hasEarlier = hasEarlier
        self.hasLater = hasLater
    }
}
