import CoreGraphics
import DahliaFoundation
import Foundation

package struct ExpandedScreenshotPresentation {
    package enum Scope {
        case allScreenshots
        case summary
    }

    package let screenshot: MeetingScreenshotRecord
    package let previewImage: CGImage?
    package let requestedAt: ContinuousClock.Instant
    package let scope: Scope

    package init(screenshot: MeetingScreenshotRecord, previewImage: CGImage? = nil, requestedAt: ContinuousClock.Instant, scope: Scope) {
        self.screenshot = screenshot
        self.previewImage = previewImage
        self.requestedAt = requestedAt
        self.scope = scope
    }
}
