import CoreGraphics

package enum ChatAddPanelLayout {
    package static let coordinateSpaceName = "CodexChatContent"
    package static let submenuSpacing: CGFloat = 4
    private static let inset: CGFloat = 8
    private static let below: CGFloat = ChatDesign.controlSize + ChatDesign.floatingPanelSpacing

    package static func width(windowBounds: CGRect, showsSubmenu: Bool = false) -> CGFloat {
        let availableWidth = windowBounds.width > 0 ? max(0, windowBounds.width - inset * 2) : 564
        return min(280, showsSubmenu ? max(0, availableWidth - submenuSpacing) / 2 : availableWidth)
    }

    package static func maximumHeight(windowBounds: CGRect) -> CGFloat {
        guard windowBounds.height > 0 else { return 320 }
        let aboveSpace = -windowBounds.minY - ChatDesign.floatingPanelSpacing - inset
        let belowSpace = windowBounds.maxY - below - inset
        return max(80, min(320, max(aboveSpace, belowSpace)))
    }

    /// Bounds are in the add button's local coordinates. Prefer below and flip only when it cannot fit.
    package static func offset(panelSize: CGSize, windowBounds: CGRect) -> CGSize {
        guard windowBounds.height > 0 else { return CGSize(width: 0, height: below) }
        let x = min(max(0, windowBounds.minX + inset), windowBounds.maxX - inset - panelSize.width)
        let y = below + panelSize.height <= windowBounds.maxY - inset
            ? below
            : -panelSize.height - ChatDesign.floatingPanelSpacing
        let constrainedY = min(max(y, windowBounds.minY + inset), windowBounds.maxY - inset - panelSize.height)
        return CGSize(width: x, height: constrainedY)
    }
}
