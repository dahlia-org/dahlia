import CoreGraphics

package enum MainSidebarLayout {
    package static let widthDefaultsKey = "DahliaSettingsSidebar.width"
    package static let minimumWidth: CGFloat = 240
    package static let defaultWidth: CGFloat = 275
    package static let maximumWidth: CGFloat = 520
    package static let minimumDetailWidth: CGFloat = 500
    package static let minimumSplitWidth = minimumWidth + minimumDetailWidth
    package static let tintOpacity = 0.7
    package static let footerHeight: CGFloat = 58

    package static func clampedWidth(_ width: CGFloat) -> CGFloat {
        min(max(width, minimumWidth), maximumWidth)
    }

    package static func effectiveWidth(_ width: CGFloat, availableWidth: CGFloat) -> CGFloat {
        min(clampedWidth(width), max(minimumWidth, availableWidth - minimumDetailWidth), availableWidth)
    }
}
