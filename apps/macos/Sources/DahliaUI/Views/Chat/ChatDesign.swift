import DahliaFoundation
import SwiftUI

package enum ChatDesign {
    /// Leading inset that aligns expanded step content with the label after its symbol.
    package static let stepContentInset: CGFloat = 24
    package static let panelCornerRadius: CGFloat = 18
    package static let contentHorizontalPadding: CGFloat = 16
    package static let composerHorizontalPadding: CGFloat = 8
    package static let composerBottomPadding: CGFloat = 20
    package static let composerContentPadding: CGFloat = 6
    package static let composerCornerRadius: CGFloat = 22
    package static let messageCornerRadius: CGFloat = 14
    package static let floatingPanelSpacing: CGFloat = 8
    package static let controlSize: CGFloat = 30
    package static let headerControlSize: CGFloat = 28
    package static let resizeAccessibilityStep: CGFloat = 20
    package static let resizeHandleOutset: CGFloat = 8
    package static let resizeEdgeThickness: CGFloat = 8
    package static let resizeCornerSize: CGFloat = 12
    package static let attachmentThumbnailSize: CGFloat = 64
    package static let messageImageSize: CGFloat = 120
    package static let configurationPanelWidth: CGFloat = 176
    package static let configurationPanelBaseHeight: CGFloat = 78
    package static let configurationRowHeight: CGFloat = 30
    package static let configurationRowSpacing: CGFloat = 2
    /// Every reasoning level Pi offers. The panel lists them all for every model, so it keeps one height; a model's
    /// unsupported ones are disabled.
    package static let reasoningEfforts = ["none", "minimal", "low", ReasoningEffortOption.defaultValue, "high", "xhigh", "max"]
    package static let modelPanelWidth: CGFloat = 216
    package static let contextDividerSpacing: CGFloat = 8

    package static func configurationPanelHeight(effortCount: Int) -> CGFloat {
        configurationPanelBaseHeight + CGFloat(effortCount) * (configurationRowHeight + configurationRowSpacing)
    }
}
