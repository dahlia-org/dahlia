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
    var sampler = ScreenSampler(ScreenOptions(window: nil, seconds: 20, adaptive: true, threshold: 5, shared: false, crop: false))
    #expect(try await sampler.sample(light, at: start).jpeg != nil)
    #expect(try await sampler.sample(dark, at: start + .milliseconds(500)).jpeg == nil)
    #expect(try await sampler.sample(dark, at: start + .seconds(2)).jpeg != nil)
    sampler.finishSample(discard: true)
    #expect(try await sampler.sample(dark, at: start + .milliseconds(2100)).jpeg != nil)
    sampler.finishSample(discard: false)
    sampler.finishSample(discard: true) // A failed filter refresh produced no new sample.
    #expect(try await sampler.sample(dark, at: start + .milliseconds(2200)).jpeg == nil)
    #expect(try await sampler.sample(light, at: start + .seconds(3)).jpeg == nil)
    #expect(try await sampler.sample(light, at: start + .seconds(5)).jpeg == nil)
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
    let preview = try #require(Screenshot.process(input, mode: "preview").jpeg)
    let previewSource = try #require(CGImageSourceCreateWithData(preview as CFData, nil))
    let previewImage = try #require(CGImageSourceCreateImageAtIndex(previewSource, 0, nil))
    #expect(max(previewImage.width, previewImage.height) <= 1280)
    #expect(throws: NativeError.self) {
        try Screenshot.process(input, mode: #"{"left":-0.1,"right":1,"top":0,"bottom":1}"#)
    }
    let result = try Screenshot.process(input, mode: #"{"left":0,"right":0.5,"top":0,"bottom":1}"#)
    let text = try #require(result.text)
    #expect(text.localizedCaseInsensitiveContains("Dahlia"))
    #expect(!text.localizedCaseInsensitiveContains("Private"))
    let jpeg = try #require(result.jpeg)
    let png = try #require(Screenshot.process(jpeg, mode: "png").png)
    let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
    #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 500)
    #expect(try Screenshot.process(input, mode: "original").text?.localizedCaseInsensitiveContains("Private") == true)
}
