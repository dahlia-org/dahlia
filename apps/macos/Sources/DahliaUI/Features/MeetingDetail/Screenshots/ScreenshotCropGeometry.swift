import CoreGraphics
import DahliaFoundation

package enum ScreenshotCropGeometry {
    package enum Handle: CaseIterable, Hashable {
        case move, topLeft, topRight, bottomLeft, bottomRight
    }

    package static let fullFrame = CGRect(x: 0, y: 0, width: 1, height: 1)

    package static func rect(for crop: ScreenshotCropRect?) -> CGRect {
        guard let crop = crop?.validated else { return fullFrame }
        return CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height)
    }

    /// All geometry uses the original image's normalized, top-left coordinate space.
    package static func adjusted(_ rect: CGRect, by delta: CGSize, handle: Handle, minimum: CGSize) -> CGRect {
        func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { min(high, max(low, value)) }
        if handle == .move {
            return CGRect(
                x: clamp(rect.minX + delta.width, 0, 1 - rect.width),
                y: clamp(rect.minY + delta.height, 0, 1 - rect.height),
                width: rect.width, height: rect.height
            )
        }
        let left = handle == .topLeft || handle == .bottomLeft
        let top = handle == .topLeft || handle == .topRight
        let minX = left ? clamp(rect.minX + delta.width, 0, rect.maxX - minimum.width) : rect.minX
        let maxX = left ? rect.maxX : clamp(rect.maxX + delta.width, rect.minX + minimum.width, 1)
        let minY = top ? clamp(rect.minY + delta.height, 0, rect.maxY - minimum.height) : rect.minY
        let maxY = top ? rect.maxY : clamp(rect.maxY + delta.height, rect.minY + minimum.height, 1)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    package static func point(for handle: Handle, in rect: CGRect) -> CGPoint {
        switch handle {
        case .move: CGPoint(x: rect.midX, y: rect.midY)
        case .topLeft: rect.origin
        case .topRight: CGPoint(x: rect.maxX, y: rect.minY)
        case .bottomLeft: CGPoint(x: rect.minX, y: rect.maxY)
        case .bottomRight: CGPoint(x: rect.maxX, y: rect.maxY)
        }
    }
}
