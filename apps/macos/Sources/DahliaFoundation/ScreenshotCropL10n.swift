import Foundation

package enum ScreenshotCropL10n {
    package static var editScreenshotCrop: String { String(localized: "Edit Screenshot Crop", bundle: L10n.bundle) }
    package static var cropShowEntireImage: String { String(localized: "Use Entire Image", bundle: L10n.bundle) }
    package static var cropDragInstructions: String { String(
        localized: "Drag the corners to resize, or drag inside to move. Use the arrow keys when a handle is focused.",
        bundle: L10n.bundle
    ) }
    package static var cropOriginalPreserved: String { String(localized: "The original image is preserved.", bundle: L10n.bundle) }
    package static var cropSelection: String { String(localized: "Crop selection", bundle: L10n.bundle) }
    package static var cropTopLeft: String { String(localized: "Top-left crop corner", bundle: L10n.bundle) }
    package static var cropTopRight: String { String(localized: "Top-right crop corner", bundle: L10n.bundle) }
    package static var cropBottomLeft: String { String(localized: "Bottom-left crop corner", bundle: L10n.bundle) }
    package static var cropBottomRight: String { String(localized: "Bottom-right crop corner", bundle: L10n.bundle) }
    package static var cropSaveFailed: String { String(
        localized: "Could not save the crop. The screenshot may have changed or become unavailable. Reopen it and try again.",
        bundle: L10n.bundle
    ) }
}
