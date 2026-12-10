import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import libwebp
import UniformTypeIdentifiers

package enum ImageEncoder {
    package static let preferredFileExtension = "webp"
    package static let defaultQuality: CGFloat = 0.80
    package static let aiInputMaximumLongEdge = 1280
    package static let screenshotAIInputMaximumLongEdge = 1568

    package static func mimeType(for data: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let typeIdentifier = CGImageSourceGetType(source) as String? else {
            return nil
        }

        return switch typeIdentifier {
        case UTType.webP.identifier: "image/webp"
        case UTType.jpeg.identifier: "image/jpeg"
        case UTType.png.identifier: "image/png"
        case UTType.gif.identifier: "image/gif"
        case UTType.tiff.identifier: "image/tiff"
        default: nil
        }
    }

    /// Reads the dimensions from the image header without decoding pixels.
    package static func pixelSize(of data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    package static func fileExtension(for mimeType: String) -> String? {
        switch mimeType.lowercased() {
        case "image/webp": "webp"
        case "image/jpeg": "jpeg"
        case "image/png": "png"
        case "image/gif": "gif"
        case "image/tiff": "tiff"
        default: nil
        }
    }

    package static func fileExtension(mimeType: String, data: Data) -> String {
        fileExtension(for: mimeType)
            ?? fileExtension(for: self.mimeType(for: data) ?? "")
            ?? preferredFileExtension
    }

    package static func encode(_ cgImage: CGImage, quality: CGFloat = Self.defaultQuality) -> Data? {
        guard quality.isFinite, (0 ... 1).contains(quality) else { return nil }
        if let data = encodeWebP(cgImage, quality: quality) {
            return data
        }
        return encode(cgImage, quality: quality, typeIdentifier: UTType.jpeg.identifier)
    }

    /// JPEG through ImageIO: under 1 ms for a 400 px image where WebP takes about 100 ms, which matters for thumbnails made while scrolling.
    package static func encodeJPEG(_ cgImage: CGImage, quality: CGFloat = Self.defaultQuality) -> Data? {
        guard quality.isFinite, (0 ... 1).contains(quality) else { return nil }
        return encode(cgImage, quality: quality, typeIdentifier: UTType.jpeg.identifier)
    }

    private static func encodeWebP(_ image: CGImage, quality: CGFloat) -> Data? {
        // ImageIO decodes WebP but cannot encode it. libwebp expects straight RGBA.
        guard image.width <= WEBP_MAX_DIMENSION, image.height <= WEBP_MAX_DIMENSION,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: image.width,
                  height: image.height,
                  bitsPerComponent: 8,
                  bytesPerRow: image.width * 4,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
              ), let pixels = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var buffer = vImage_Buffer(
            data: pixels,
            height: vImagePixelCount(image.height),
            width: vImagePixelCount(image.width),
            rowBytes: context.bytesPerRow
        )
        var destination = buffer
        guard vImageUnpremultiplyData_RGBA8888(&buffer, &destination, vImage_Flags(kvImageDoNotTile)) == kvImageNoError else {
            return nil
        }
        var output: UnsafeMutablePointer<UInt8>?
        // The simple API uses lossy compression, the default preset, and method 4.
        let count = withExtendedLifetime(context) {
            WebPEncodeRGBA(
                pixels.assumingMemoryBound(to: UInt8.self),
                Int32(image.width), Int32(image.height), Int32(context.bytesPerRow),
                Float(quality * 100), &output
            )
        }
        defer { WebPFree(output) }
        guard count > 0, let output else { return nil }
        return Data(bytes: output, count: count)
    }

    private static func encode(_ cgImage: CGImage, quality: CGFloat, typeIdentifier: String) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, typeIdentifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, [
            kCGImageDestinationLossyCompressionQuality: quality,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    package static func resizedIfPossible(_ data: Data, maxLongEdge: Int, quality: CGFloat = Self.defaultQuality) -> Data? {
        guard let thumbnail = CGImageDecoder.decode(data, maxPixelSize: maxLongEdge) else { return nil }
        return encode(thumbnail, quality: quality)
    }

    package static func resized(_ data: Data, maxLongEdge: Int, quality: CGFloat = Self.defaultQuality) -> Data {
        resizedIfPossible(data, maxLongEdge: maxLongEdge, quality: quality) ?? data
    }

    /// Preserves encoded bytes when already within bounds, avoiding another lossy encode.
    package static func downscaled(_ data: Data, maxLongEdge: Int) -> Data {
        guard maxLongEdge > 0, let size = pixelSize(of: data),
              max(size.width, size.height) > maxLongEdge else { return data }
        return resized(data, maxLongEdge: maxLongEdge)
    }

    /// Scales a `CGImage` down to `maxLongEdge` while preserving aspect ratio. Returns the original if already within bounds.
    package static func downscaled(_ image: CGImage, maxLongEdge: Int) -> CGImage {
        let longEdge = max(image.width, image.height)
        guard maxLongEdge > 0, longEdge > maxLongEdge else { return image }
        let scale = Double(maxLongEdge) / Double(longEdge)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
              ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    /// Crops encoded image bytes to `cropRect` and re-encodes them. Returns nil if decoding, cropping, or encoding fails.
    package static func cropped(
        _ data: Data,
        to cropRect: ScreenshotCropRect,
        quality: CGFloat = Self.defaultQuality
    ) -> (data: Data, mimeType: String)? {
        guard let image = CGImageDecoder.decode(data),
              let croppedImage = cropRect.cropping(image),
              let encoded = encode(croppedImage, quality: quality),
              let mimeType = mimeType(for: encoded) else { return nil }
        return (encoded, mimeType)
    }
}
