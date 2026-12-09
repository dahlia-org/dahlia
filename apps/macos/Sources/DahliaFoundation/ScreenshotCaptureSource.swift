import CoreGraphics

package enum ScreenshotCaptureSource: Hashable, Sendable {
    case none
    case entireDesktop
    case window(CGWindowID)

    package var isSelected: Bool {
        self != .none
    }
}
