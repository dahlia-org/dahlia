import CoreGraphics

package enum ScreenshotOverlayZoom {
    package static let minimum: CGFloat = 0.5
    package static let maximum: CGFloat = 2
    package static let step: CGFloat = 0.25

    package static func clamped(_ zoom: CGFloat) -> CGFloat {
        min(maximum, max(minimum, zoom))
    }
}
