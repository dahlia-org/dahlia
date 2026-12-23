import Foundation
import ImageIO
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

struct Screenshot: Encodable {
    let jpeg: Data?
    let text: String?
    var png: Data?

    static func encodeJPEG(_ image: CGImage) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw NativeError("画像を変換できません。")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw NativeError("画像を保存できません。") }
        return output as Data
    }

    static func process(_ data: Data, mode: String) throws -> Screenshot {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw NativeError("画像を開けません。") }
        if mode == "preview" {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 1280]
            guard let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw NativeError("画像を縮小できません。")
            }
            return try Screenshot(jpeg: encodeJPEG(preview), text: nil)
        }
        guard let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw NativeError("画像を開けません。") }
        if mode == "png" {
            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
                throw NativeError("画像を変換できません。")
            }
            CGImageDestinationAddImage(destination, original, nil)
            guard CGImageDestinationFinalize(destination) else { throw NativeError("画像を変換できません。") }
            return Screenshot(jpeg: nil, text: nil, png: output as Data)
        }
        var image = original
        var jpeg: Data?
        if mode != "original" {
            let crop = try JSONDecoder().decode(Crop.self, from: Data(mode.utf8))
            guard let region = original.cropping(to: try crop.rectangle(in: original)) else {
                throw NativeError("切り抜きに失敗しました。")
            }
            image = region
            jpeg = try encodeJPEG(region)
        }
        let recognition = VNRecognizeTextRequest()
        recognition.recognitionLanguages = ["ja-JP", "en-US"]
        recognition.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([recognition])
        let text = (recognition.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        return Screenshot(jpeg: jpeg, text: text)
    }
}
