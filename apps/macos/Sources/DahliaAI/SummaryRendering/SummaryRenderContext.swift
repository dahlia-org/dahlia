import DahliaFoundation
import Foundation

package struct SummaryRenderContext {
    package let meetingId: UUID
    package let createdAt: Date
    package let screenshots: [MeetingScreenshotRecord]

    package init(
        meetingId: UUID,
        createdAt: Date,
        screenshots: [MeetingScreenshotRecord] = []
    ) {
        self.meetingId = meetingId
        self.createdAt = createdAt
        self.screenshots = screenshots
    }
}
