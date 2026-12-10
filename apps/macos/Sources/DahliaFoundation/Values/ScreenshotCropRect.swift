import CoreGraphics
import Foundation

/// Normalized top-left crop rectangle within the stored original screenshot image (`0...1`).
public struct ScreenshotCropRect: Codable, Equatable, Hashable, Sendable {
    private static let boundsTolerance = 1e-6

    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init?(x: Double, y: Double, width: Double, height: Double) {
        guard x.isFinite, y.isFinite, width.isFinite, height.isFinite,
              x >= 0, y >= 0, width > 0, height > 0,
              x + width <= 1 + Self.boundsTolerance,
              y + height <= 1 + Self.boundsTolerance else { return nil }
        let clampedWidth = min(width, 1 - x)
        let clampedHeight = min(height, 1 - y)
        guard clampedWidth > 0, clampedHeight > 0 else { return nil }
        if x == 0, y == 0, clampedWidth == 1, clampedHeight == 1 { return nil }
        self.x = x
        self.y = y
        self.width = clampedWidth
        self.height = clampedHeight
    }

    public init?(pixelRect: CGRect, imageSize: CGSize) {
        guard imageSize.width > 0, imageSize.height > 0,
              imageSize.width.isFinite, imageSize.height.isFinite,
              pixelRect.minX.isFinite, pixelRect.minY.isFinite,
              pixelRect.width.isFinite, pixelRect.height.isFinite,
              pixelRect.width > 0, pixelRect.height > 0 else { return nil }
        let bounds = CGRect(origin: .zero, size: imageSize)
        guard bounds.contains(pixelRect) else { return nil }
        self.init(
            x: Double(pixelRect.minX / imageSize.width),
            y: Double(pixelRect.minY / imageSize.height),
            width: Double(pixelRect.width / imageSize.width),
            height: Double(pixelRect.height / imageSize.height)
        )
    }

    /// Re-validates coordinates decoded from persisted metadata; returns nil for invalid or full-frame rectangles.
    public var validated: Self? {
        Self(x: x, y: y, width: width, height: height)
    }

    public static func decode(from json: String?) -> Self? {
        guard let json else { return nil }
        return (try? JSONDecoder().decode(Self.self, from: Data(json.utf8)))?.validated
    }

    public var cacheKey: String {
        [x, y, width, height].map { String(($0 == 0 ? 0 : $0).bitPattern, radix: 16) }.joined(separator: ",")
    }

    public func sourceHash(for contentHash: String) -> String {
        "\(contentHash):crop:\(cacheKey)"
    }

    public func pixelRect(in imageSize: CGSize) -> CGRect? {
        guard let valid = validated,
              imageSize.width > 0, imageSize.height > 0,
              imageSize.width.isFinite, imageSize.height.isFinite else { return nil }
        let minX = max(0, min(imageSize.width, (CGFloat(valid.x) * imageSize.width).rounded()))
        let minY = max(0, min(imageSize.height, (CGFloat(valid.y) * imageSize.height).rounded()))
        let maxX = max(minX, min(imageSize.width, (CGFloat(valid.x + valid.width) * imageSize.width).rounded()))
        let maxY = max(minY, min(imageSize.height, (CGFloat(valid.y + valid.height) * imageSize.height).rounded()))
        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        guard rect.width >= 1, rect.height >= 1 else { return nil }
        return rect
    }

    public func cropping(_ image: CGImage) -> CGImage? {
        guard let rect = pixelRect(in: CGSize(width: image.width, height: image.height)) else { return nil }
        return image.cropping(to: rect)
    }
}
