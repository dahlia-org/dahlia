import CoreGraphics

package enum MainChatSidebarLayout {
    package static let widthDefaultsKey = "DahliaChatSidebar.width"
    package static let minimumWidth: CGFloat = 320
    package static let defaultWidth: CGFloat = 380
    package static let maximumWidth: CGFloat = 520
    package static let minimumContentWidth: CGFloat = 500

    package static func clampedWidth(_ width: CGFloat) -> CGFloat {
        min(max(width, minimumWidth), maximumWidth)
    }

    package static func effectiveWidth(
        _ width: CGFloat,
        availableWidth: CGFloat,
        contentMinimumWidth: CGFloat = minimumContentWidth
    ) -> CGFloat {
        min(clampedWidth(width), max(minimumWidth, availableWidth - contentMinimumWidth), availableWidth)
    }
}
