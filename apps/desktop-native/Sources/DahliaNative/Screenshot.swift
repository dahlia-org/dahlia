import Accelerate
import Foundation
import ImageIO
import libwebp
import UniformTypeIdentifiers
import Vision

struct Crop: Codable {
    let left: Double
    let top: Double
    let right: Double
    let bottom: Double

    func rectangle(in image: CGImage) throws -> CGRect {
        guard 0 <= left, left < right, right <= 1, 0 <= top, top < bottom, bottom <= 1 else {
            throw NativeError("切り抜き範囲が正しくありません。")
        }
        let width = Double(image.width)
        let height = Double(image.height)
        let originX = pixelEdge(left * width, rounding: .down)
        let originY = pixelEdge(top * height, rounding: .down)
        let rect = CGRect(x: originX, y: originY,
                          width: pixelEdge(right * width, rounding: .up) - originX,
                          height: pixelEdge(bottom * height, rounding: .up) - originY)
        guard rect.width >= 2, rect.height >= 2 else { throw NativeError("切り抜き範囲が小さすぎます。") }
        return rect
    }

    private func pixelEdge(_ value: Double, rounding rule: FloatingPointRoundingRule) -> Double {
        let nearest = value.rounded()
        return abs(value - nearest) <= value.ulp * 2 ? nearest : value.rounded(rule)
    }
}

struct ImageEncoding: Decodable {
    enum Format: String, Decodable { case webp, jpeg, png }

    static let preview = ImageEncoding(format: .jpeg, quality: 93)
    static let png = ImageEncoding(format: .png, quality: 100)

    let format: Format
    let quality: Int

    func encode(_ image: CGImage) throws -> Data {
        guard (0 ... 100).contains(quality) else { throw NativeError("画質が正しくありません。") }
        let data = switch format {
        case .webp: encodeWebP(image)
        case .jpeg: encode(image, type: .jpeg)
        case .png: encode(image, type: .png)
        }
        guard let data else { throw NativeError("画像を保存できません。") }
        return data
    }

    private func encode(_ image: CGImage, type: UTType) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [
            kCGImageDestinationLossyCompressionQuality: Double(quality) / 100,
        ] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    private func encodeWebP(_ image: CGImage) -> Data? {
        // ImageIO decodes WebP but cannot encode it. libwebp expects straight RGBA.
        guard image.width <= WEBP_MAX_DIMENSION, image.height <= WEBP_MAX_DIMENSION,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: image.width * 4, space: colorSpace,
                                      bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var buffer = vImage_Buffer(data: pixels, height: vImagePixelCount(image.height), width: vImagePixelCount(image.width),
                                   rowBytes: context.bytesPerRow)
        var destination = buffer
        guard vImageUnpremultiplyData_RGBA8888(&buffer, &destination, vImage_Flags(kvImageDoNotTile)) == kvImageNoError else {
            return nil
        }
        var output: UnsafeMutablePointer<UInt8>?
        let count = withExtendedLifetime(context) {
            WebPEncodeRGBA(pixels.assumingMemoryBound(to: UInt8.self), Int32(image.width), Int32(image.height),
                           Int32(context.bytesPerRow), Float(quality), &output)
        }
        defer { WebPFree(output) }
        guard count > 0, let output else { return nil }
        return Data(bytes: output, count: count)
    }
}

struct Screenshot: Encodable {
    enum Mode {
        case preview, png, original
        case encode(ImageEncoding)
        case crop(Crop, ImageEncoding)

        init(_ arguments: [String]) throws {
            let decoder = JSONDecoder()
            func encoding() throws -> ImageEncoding {
                guard arguments.count == 2 else { throw NativeError("画像形式を指定してください。") }
                return try decoder.decode(ImageEncoding.self, from: Data(arguments[1].utf8))
            }
            switch arguments.first ?? "original" {
            case "preview": self = .preview
            case "png": self = .png
            case "original": self = .original
            case "encode": self = try .encode(encoding())
            case let crop: self = try .crop(decoder.decode(Crop.self, from: Data(crop.utf8)), encoding())
            }
        }
    }

    let image: Data?
    let text: String?

    static func process(_ data: Data, mode: Mode) throws -> Screenshot {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw NativeError("画像を開けません。") }
        func original() throws -> CGImage {
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw NativeError("画像を開けません。") }
            return image
        }
        switch mode {
        case .preview:
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 1280]
            guard let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw NativeError("画像を縮小できません。")
            }
            return try Screenshot(image: ImageEncoding.preview.encode(preview), text: nil)
        case .png: return try Screenshot(image: ImageEncoding.png.encode(original()), text: nil)
        case let .encode(encoding): return try Screenshot(image: encoding.encode(original()), text: nil)
        case .original: return try Screenshot(image: nil, text: recognizeText(in: original()))
        case let .crop(crop, encoding):
            let image = try original()
            guard let region = try image.cropping(to: crop.rectangle(in: image)) else { throw NativeError("切り抜きに失敗しました。") }
            return try Screenshot(image: encoding.encode(region), text: recognizeText(in: region))
        }
    }

    private static func recognizeText(in image: CGImage) throws -> String {
        let recognition = VNRecognizeTextRequest()
        recognition.recognitionLanguages = ["ja-JP", "en-US"]
        recognition.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([recognition])
        return (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
