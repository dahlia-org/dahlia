import SwiftUI

package enum MainSearchDesign {
    package static let recentResultLimit = 6
    package static let meetingPageSize = 50
    package static let screenshotPageSize = 20
    package static let projectResultLimit = 50
    package static let panelWidth: CGFloat = 680
    package static let panelMaximumHeight: CGFloat = 620
    package static let panelCornerRadius: CGFloat = 20
    package static let rowCornerRadius: CGFloat = 10
    package static let screenshotGridSpacing: CGFloat = 8
    package static let screenshotImageMaxPixelSize = 640
    package static let screenshotHoverCardWidth: CGFloat = 360
    package static let screenshotColumns = [
        GridItem(.adaptive(minimum: 144, maximum: 200), spacing: screenshotGridSpacing),
    ]
}
