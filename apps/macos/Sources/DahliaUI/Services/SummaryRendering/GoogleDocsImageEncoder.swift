import DahliaFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

package enum GoogleDocsImageEncoder {
    package struct EncodedImage {
        package let data: Data
        package let pixelWidth: Int
        package let pixelHeight: Int

        package init(data: Data, pixelWidth: Int, pixelHeight: Int) {
            self.data = data
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
        }
    }

    private static let maxLongEdge = 1600

    package static func encode(_ data: Data) -> EncodedImage? {
        guard let image = CGImageDecoder.decode(data, maxPixelSize: maxLongEdge) else { return nil }

        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            encoded,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: ImageEncoder.defaultQuality,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }

        return EncodedImage(
            data: encoded as Data,
            pixelWidth: image.width,
            pixelHeight: image.height
        )
    }
}
