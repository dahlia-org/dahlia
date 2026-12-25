import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DahliaNative

@Test func adaptiveCaptureWaitsForSettledChangesAndSkipsRevisits() async throws {
    let context = try #require(CGContext(data: nil, width: 320, height: 240, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
    let dark = try #require(context.makeImage())
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
    let light = try #require(context.makeImage())
    let start = ContinuousClock.now
    var sampler = ScreenSampler(ScreenOptions(window: nil, seconds: 20, adaptive: true, threshold: 5, shared: false, crop: false,
                                              encoding: ImageEncoding(format: .webp, quality: 80)))
    #expect(try await sampler.sample(light, at: start).image.map(isWebP) == true)
    #expect(try await sampler.sample(dark, at: start + .milliseconds(500)).image == nil)
    #expect(try await sampler.sample(dark, at: start + .seconds(2)).image != nil)
    sampler.finishSample(discard: true)
    #expect(try await sampler.sample(dark, at: start + .milliseconds(2100)).image != nil)
    sampler.finishSample(discard: false)
    sampler.finishSample(discard: true) // A failed filter refresh produced no new sample.
    #expect(try await sampler.sample(dark, at: start + .milliseconds(2200)).image == nil)
    #expect(try await sampler.sample(light, at: start + .seconds(3)).image == nil)
    #expect(try await sampler.sample(light, at: start + .seconds(5)).image == nil)
}

private func isWebP(_ data: Data) -> Bool {
    data.prefix(4) == Data("RIFF".utf8) && data.dropFirst(8).prefix(4) == Data("WEBP".utf8)
}

@Test func imageEncodingWritesTheRequestedFormat() throws {
    let context = try #require(CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
    let image = try #require(context.makeImage())
    let webp = try ImageEncoding(format: .webp, quality: 80).encode(image)
    #expect(isWebP(webp))
    #expect(try ImageEncoding(format: .jpeg, quality: 80).encode(image).prefix(3) == Data([0xFF, 0xD8, 0xFF]))
    #expect(try ImageEncoding(format: .png, quality: 80).encode(image).prefix(8) ==
        Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
    let source = try #require(CGImageSourceCreateWithData(webp as CFData, nil))
    let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect((decoded.width, decoded.height) == (64, 48))
    #expect(throws: NativeError.self) { try ImageEncoding(format: .webp, quality: 101).encode(image) }
    #expect(throws: NativeError.self) { try Screenshot.Mode(["encode"]) }
}

@Test func screenshotCropPreservesPixelEdges() throws {
    let context = try #require(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
    let image = try #require(context.makeImage())
    let aligned = Crop(left: 0.29, top: 0.57, right: 0.55, bottom: 0.99)
    #expect(try aligned.rectangle(in: image) == CGRect(x: 29, y: 57, width: 26, height: 42))
    let fractional = Crop(left: 0.291, top: 0.571, right: 0.551, bottom: 0.991)
    #expect(try fractional.rectangle(in: image) == CGRect(x: 29, y: 57, width: 27, height: 43))
    #expect(throws: NativeError.self) {
        try Crop(left: 0.29, top: 0, right: 0.30, bottom: 1).rectangle(in: image)
    }
}

@Test func screenshotRegionAndRecognition() throws {
    let context = try #require(CGContext(data: nil, width: 1000, height: 300, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 1000, height: 300))
    let font = CTFontCreateWithName("Helvetica" as CFString, 64, nil)
    for (offset, word) in [(30, "Dahlia"), (570, "Private")] {
        context.textPosition = CGPoint(x: offset, y: 110)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ])), context)
    }
    let data = NSMutableData()
    let writer = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(writer, try #require(context.makeImage()), nil)
    try #require(CGImageDestinationFinalize(writer))
    let input = data as Data
    let preview = try #require(Screenshot.process(input, mode: .preview).image)
    #expect(preview.prefix(3) == Data([0xFF, 0xD8, 0xFF]))
    let previewSource = try #require(CGImageSourceCreateWithData(preview as CFData, nil))
    let previewImage = try #require(CGImageSourceCreateImageAtIndex(previewSource, 0, nil))
    #expect(max(previewImage.width, previewImage.height) <= 1280)
    let webp = #"{"format":"webp","quality":80}"#
    #expect(throws: NativeError.self) {
        try Screenshot.process(input, mode: Screenshot.Mode([#"{"left":-0.1,"right":1,"top":0,"bottom":1}"#, webp]))
    }
    let result = try Screenshot.process(input, mode: Screenshot.Mode([#"{"left":0,"right":0.5,"top":0,"bottom":1}"#, webp]))
    let text = try #require(result.text)
    #expect(text.localizedCaseInsensitiveContains("Dahlia"))
    #expect(!text.localizedCaseInsensitiveContains("Private"))
    let cropped = try #require(result.image)
    #expect(isWebP(cropped))
    let png = try #require(Screenshot.process(cropped, mode: .png).image)
    let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
    #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 500)
    let encoded = try #require(Screenshot.process(input, mode: Screenshot.Mode(["encode", webp])).image)
    #expect(isWebP(encoded))
    #expect(try Screenshot.process(input, mode: .original).text?.localizedCaseInsensitiveContains("Private") == true)
}
