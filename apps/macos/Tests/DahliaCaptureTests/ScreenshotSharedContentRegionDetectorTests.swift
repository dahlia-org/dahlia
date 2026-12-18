import CoreGraphics
import DahliaFoundation
import Foundation
@testable import DahliaCapture
#if canImport(Testing)
    import Testing

    struct ScreenshotSharedContentRegionDetectorTests {
        @Test(arguments: [
            (CGRect(x: 32, y: 54, width: 576, height: 252), 0, false),
            (CGRect(x: 32, y: 54, width: 576, height: 252), 24, false),
            (CGRect(x: 32, y: 54, width: 576, height: 252), 24, true),
            (CGRect(x: 96, y: 16, width: 448, height: 252), 0, true),
            (CGRect(x: 160, y: 32, width: 320, height: 240), 0, false),
            (CGRect(x: 128, y: 20, width: 384, height: 216), 0, false),
        ])
        func detectsSharedRegionInTopLeftCoordinates(_ expected: CGRect, radius: Int, dark: Bool) async throws {
            let image = try makeImage(
                width: 640,
                height: 360,
                sharedContentRect: CGRect(x: expected.minX, y: 360 - expected.maxY, width: expected.width, height: expected.height),
                cornerRadius: CGFloat(radius),
                sharedContentIsDark: dark
            )
            #expect(await ScreenshotSharedContentRegionDetector.analyze(image)?.candidate == expected)
        }

        @Test(arguments: [
            CGRect?.none,
            CGRect(x: 0, y: 0, width: 640, height: 360),
            CGRect(x: 140, y: 10, width: 220, height: 340),
            CGRect(x: 20, y: 20, width: 160, height: 90),
        ])
        func fallsBackToOriginalWhenNoSharedRegionQualifies(_ rect: CGRect?) async throws {
            let image = try makeImage(width: 640, height: 360, sharedContentRect: rect)
            #expect(await ScreenshotSharedContentRegionDetector.analyze(image)?.candidate == nil)
        }

        @Test(arguments: [
            CGRect(x: 128, y: 292, width: 202, height: 24),
            CGRect(x: 64, y: 292, width: 480, height: 32),
            CGRect(x: 128, y: 12, width: 202, height: 24),
            CGRect(x: 0, y: 292, width: 640, height: 32),
            CGRect(x: 12, y: 292, width: 100, height: 28),
            CGRect(x: 110, y: 160, width: 18, height: 8),
            CGRect(x: 0, y: 278, width: 640, height: 4),
        ], [
            CGRect(x: 4, y: 2, width: 632, height: 356),
            CGRect(x: 12, y: 2, width: 616, height: 356),
            CGRect(x: 0, y: 0, width: 640, height: 360),
        ])
        func keepsHeadingOutsideFullScreenChart(_ heading: CGRect, _ slide: CGRect) async throws {
            let processor = AutomaticScreenshotFrameProcessor()
            for showHeading in [false, true] {
                let page = showHeading ? slide : CGRect(x: 0, y: 0, width: 640, height: 360)
                let image = try makeImage(width: 640, height: 360, sharedContentRect: page) { context in
                    if showHeading {
                        context.setFillColor(CGColor(gray: 0.1, alpha: 1))
                        context.fill(heading)
                    }
                    context.setFillColor(CGColor(gray: 0.5, alpha: 1))
                    context.fill(CGRect(x: 128, y: 54, width: 384, height: 216))
                }
                let result = await processor.prepare(image, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
                let frame = try #require(result)
                #expect((frame.cropRect == nil) == showHeading)
                #expect(frame.fingerprintsSharedContent != showHeading)
            }
        }

        @Test(arguments: [
            CGRect(x: 32, y: 24, width: 576, height: 240),
            CGRect(x: 8, y: 20, width: 624, height: 238),
        ])
        func headingOnDetectionMissClearsPreviousChart(_ chart: CGRect) async throws {
            let processor = AutomaticScreenshotFrameProcessor()
            let slide = CGRect(x: 0, y: 0, width: 640, height: 360)
            for title in [false, true] {
                let image = try makeImage(width: 640, height: 360, sharedContentRect: slide) { context in
                    context.setFillColor(CGColor(gray: 0.5, alpha: 1))
                    context.fill(chart)
                    if title {
                        context.setFillColor(CGColor(gray: 0.1, alpha: 1))
                        context.fill(CGRect(x: 32, y: 310, width: 202, height: 24))
                    }
                }
                let result = await processor.prepare(image, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
                let frame = try #require(result)
                #expect((frame.cropRect == nil) == title)
                #expect(frame.fingerprintsSharedContent != title)
            }
            #expect(await processor.stabilizedSharedContentRegion(nil, imageSize: slide.size) == nil)
        }

        @Test(arguments: [4, 6])
        func dividerUnderTitleIsNotAGalleryBoundary(_ thickness: Int) async throws {
            let slide = CGRect(x: 4, y: 2, width: 632, height: 356)
            let image = try makeImage(width: 640, height: 360, sharedContentRect: slide) { context in
                context.setFillColor(CGColor(gray: 0.5, alpha: 1))
                context.fill(CGRect(x: 112, y: 24, width: 416, height: 172))
                context.setFillColor(CGColor(gray: 0.1, alpha: 1))
                context.fill(CGRect(x: 32, y: 310, width: 202, height: 24))
                context.fill(CGRect(x: 4, y: 302 - thickness, width: 632, height: thickness))
            }
            let processor = AutomaticScreenshotFrameProcessor()
            let result = await processor.prepare(image, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
            let frame = try #require(result)
            #expect(frame.cropRect == nil)
            #expect(!frame.fingerprintsSharedContent)
        }

        @Test(arguments: [true, false], [(40, 0.4), (40, 0.82), (84, 0.4), (84, 0.82)])
        func keepsLightBandOnGrayPage(_ heading: Bool, _ layout: (Int, CGFloat)) async throws {
            let (bandHeight, gray) = layout
            let slide = CGRect(x: 0, y: 0, width: 640, height: 360)
            let image = try makeImage(width: 640, height: 360, sharedContentRect: slide) { context in
                context.setFillColor(CGColor(gray: gray, alpha: 1))
                context.fill(CGRect(x: 0, y: heading ? 0 : bandHeight, width: 640, height: 360 - bandHeight))
                context.setFillColor(CGColor(gray: 0.5, alpha: 1))
                context.fill(CGRect(x: 128, y: heading ? 54 : 90, width: 384, height: 216))
                context.setFillColor(CGColor(gray: 0.1, alpha: 1))
                context.fill(CGRect(x: 32, y: (heading ? 360 - bandHeight / 2 : bandHeight / 2) - 10, width: 202, height: 20))
            }
            let processor = AutomaticScreenshotFrameProcessor()
            let result = await processor.prepare(image, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
            let frame = try #require(result)
            #expect(frame.cropRect == nil)
            #expect(!frame.fingerprintsSharedContent)
        }

        @Test
        func largeChartDoesNotHideSlideTitle() async throws {
            let image = try makeImage(width: 640, height: 360, sharedContentRect: CGRect(x: 0, y: 0, width: 640, height: 360)) { context in
                context.setFillColor(CGColor(gray: 0.5, alpha: 1))
                context.fill(CGRect(x: 40, y: 40, width: 560, height: 256))
                context.setFillColor(CGColor(gray: 0.1, alpha: 1))
                context.fill(CGRect(x: 128, y: 306, width: 202, height: 32))
            }
            let processor = AutomaticScreenshotFrameProcessor()
            let result = await processor.prepare(image, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
            let frame = try #require(result)
            #expect(frame.cropRect == nil)
            #expect(!frame.fingerprintsSharedContent)
        }

        @Test
        func internalDividerPreservesSlideCrop() async throws {
            let slide = CGRect(x: 80, y: 44, width: 480, height: 270)
            for (lower, upper) in [(10, 10), (0, 10), (10, 0)] {
                let image = try makeImage(width: 640, height: 360, sharedContentRect: slide) { context in
                    context.setFillColor(CGColor(gray: 0.1, alpha: 1))
                    context.fill(CGRect(x: 312, y: 44 + lower, width: 16, height: 270 - lower - upper))
                }
                let processor = AutomaticScreenshotFrameProcessor()
                let result = await processor.prepare(image, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
                let frame = try #require(result)
                #expect(frame.fingerprintsSharedContent)
                #expect(frame.cropRect?.pixelRect(in: CGSize(width: 640, height: 360)) == CGRect(x: 80, y: 46, width: 480, height: 270))
            }
        }

        @Test
        func alignedPanesKeepCaptionsInTheFrame() async throws {
            let processor = AutomaticScreenshotFrameProcessor()
            let slide = CGRect(x: 8, y: 50, width: 624, height: 260)
            let divided = try makeImage(width: 640, height: 360, sharedContentRect: slide) { context in
                context.setFillColor(CGColor(gray: 0.1, alpha: 1))
                context.fill(CGRect(x: 312, y: 70, width: 16, height: 220))
            }
            let shared = await processor.prepare(divided, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
            #expect(shared?.cropRect?.pixelRect(in: CGSize(width: 640, height: 360)) == slide)
            for captions in [false, true] {
                let image = try makeImage(width: 640, height: 360, sharedContentRect: nil) { context in
                    context.setFillColor(CGColor(gray: 0.4, alpha: 1))
                    context.fill(CGRect(x: 8, y: 50, width: 304, height: 260))
                    context.setFillColor(CGColor(gray: 0.65, alpha: 1))
                    context.fill(CGRect(x: 328, y: 50, width: 304, height: 260))
                    if captions {
                        context.setFillColor(CGColor(gray: 0.95, alpha: 1))
                        context.fill(CGRect(x: 200, y: 12, width: 240, height: 20))
                    }
                }
                let result = await processor.prepare(image, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
                let frame = try #require(result)
                #expect(frame.cropRect == nil)
                #expect(!frame.fingerprintsSharedContent)
            }
        }

        @Test
        func participantGridDoesNotSelectATile() async throws {
            let image = try makeImage(width: 640, height: 360, sharedContentRect: nil, participantGrid: true)
            #expect(await ScreenshotSharedContentRegionDetector.analyze(image)?.candidate == nil)
        }

        @Test(arguments: [
            // Meet side tiles, Teams top gallery, Zoom floating participant panel.
            (CGRect(x: 12, y: 44, width: 464, height: 262), CGRect(x: 490, y: 22, width: 144, height: 310), 1, 4),
            (CGRect(x: 96, y: 94, width: 448, height: 252), CGRect(x: 40, y: 8, width: 560, height: 76), 5, 1),
            (CGRect(x: 64, y: 36, width: 512, height: 288), CGRect(x: 510, y: 14, width: 124, height: 80), 1, 1),
        ])
        func separatesSlidesFromParticipants(_ slide: CGRect, gallery: CGRect, columns: Int, rows: Int) async throws {
            let image = try makeImage(width: 640, height: 360, sharedContentRect: nil) { context in
                context.translateBy(x: 0, y: 360)
                context.scaleBy(x: 1, y: -1)
                context.setFillColor(CGColor(gray: 0.25, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 640, height: 8))
                context.setFillColor(CGColor(gray: 0.95, alpha: 1))
                context.fill(slide)
                context.setFillColor(CGColor(gray: 0.3, alpha: 1))
                context.fill(slide.insetBy(dx: 24, dy: 42))
                let width = gallery.width / CGFloat(columns)
                let height = gallery.height / CGFloat(rows)
                for column in 0 ..< columns {
                    for row in 0 ..< rows {
                        let tile = CGRect(
                            x: gallery.minX + CGFloat(column) * width, y: gallery.minY + CGFloat(row) * height,
                            width: width, height: height
                        )
                        context.setFillColor(CGColor(gray: 0.4 + CGFloat(column + row) * 0.1, alpha: 1))
                        context.fill(tile.insetBy(dx: 2, dy: 2))
                    }
                }
            }
            let region = try #require(await ScreenshotSharedContentRegionDetector.analyze(image)?.candidate)
            let intersection = region.intersection(slide)
            let overlap = intersection.width * intersection.height
            #expect(overlap / (region.width * region.height + slide.width * slide.height - overlap) >= 0.90)
        }

        @Test
        func fullWidthShareBelowLightGallery() async throws {
            let image = try makeImage(width: 640, height: 450, sharedContentRect: nil) { context in
                context.setFillColor(CGColor(gray: 0.65, alpha: 1))
                context.fill(CGRect(x: 0, y: 360, width: 640, height: 90))
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
            }
            let processor = AutomaticScreenshotFrameProcessor()
            let result = await processor.prepare(image, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
            let frame = try #require(result)
            #expect(frame.fingerprintsSharedContent)
            #expect(frame.cropRect?.pixelRect(in: CGSize(width: 640, height: 450)) == CGRect(x: 0, y: 90, width: 640, height: 360))
        }

        @Test(arguments: [true, false])
        func detachedToolbarDoesNotCancelSlideCrop(_ atTop: Bool) async throws {
            let processor = AutomaticScreenshotFrameProcessor()
            let slide = CGRect(x: 80, y: atTop ? 30 : 60, width: 480, height: 270)
            for labels in [false, true] {
                let image = try makeImage(width: 640, height: 360, sharedContentRect: slide) { context in
                    context.setFillColor(CGColor(gray: 0.98, alpha: 1))
                    context.fill(CGRect(x: 0, y: atTop ? 306 : 48, width: 640, height: 6))
                    if labels {
                        for x in stride(from: 200, to: 440, by: 10) {
                            context.fill(CGRect(x: x, y: atTop ? 328 : 16, width: 4, height: 16))
                        }
                    }
                }
                let result = await processor.prepare(image, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
                let frame = try #require(result)
                #expect(frame.fingerprintsSharedContent)
                #expect(frame.cropRect?.pixelRect(in: CGSize(width: 640, height: 360)) ==
                    CGRect(x: 80, y: 360 - slide.maxY, width: 480, height: 270))
            }
        }

        @Test(arguments: [true, false], [8, 20])
        func inverseTitleDoesNotGetCropped(_ atTop: Bool, padding: Int) async throws {
            let page = CGRect(x: 0, y: 0, width: 640, height: 360)
            let image = try makeImage(width: 640, height: 360, sharedContentRect: page) { context in
                context.setFillColor(CGColor(gray: 0.5, alpha: 1))
                context.fill(CGRect(x: 128, y: 54, width: 384, height: 216))
                let bandHeight = 24 + padding
                let y = atTop ? 360 - bandHeight : 0
                context.setFillColor(CGColor(gray: 0.1, alpha: 1))
                context.fill(CGRect(x: 0, y: y, width: 640, height: bandHeight))
                context.setFillColor(CGColor(gray: 0.98, alpha: 1))
                for x in stride(from: 32, to: 220, by: 10) {
                    context.fill(CGRect(x: x, y: atTop ? y + padding : 8, width: 4, height: 16))
                }
            }
            let processor = AutomaticScreenshotFrameProcessor()
            let result = await processor.prepare(image, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
            let frame = try #require(result)
            #expect(frame.cropRect == nil)
            #expect(!frame.fingerprintsSharedContent)
        }

        @Test(arguments: [true, false])
        func separatesDenseDockFromPlainFooter(_ hasIcons: Bool) async throws {
            let image = try makeImage(width: 640, height: 360, sharedContentRect: nil) { context in
                context.setFillColor(CGColor(gray: 0.2, alpha: 1))
                context.fill(CGRect(x: 70, y: 108, width: 500, height: 224))
                context.setFillColor(CGColor(gray: 0.95, alpha: 1))
                context.fill(CGRect(x: 70, y: 108, width: 500, height: 18))
                if hasIcons {
                    context.setFillColor(CGColor(gray: 0.05, alpha: 1))
                    for offset in stride(from: 90, to: 550, by: 8) {
                        context.fill(CGRect(x: offset, y: 112, width: 4, height: 10))
                    }
                }
            }
            let processor = AutomaticScreenshotFrameProcessor()
            let result = await processor.prepare(image, detectsChangesInSharedContentOnly: true, cropsToSharedContent: true)
            let frame = try #require(result)
            #expect(frame.fingerprintsSharedContent)
            let rect = try #require(frame.cropRect?.pixelRect(in: CGSize(width: 640, height: 360)))
            #expect(rect.minY == 28)
            #expect(rect.maxY == (hasIcons ? 234 : 252))
        }

        private func makeImage(
            width: Int,
            height: Int,
            sharedContentRect: CGRect?,
            cornerRadius: CGFloat = 0,
            sharedContentIsDark: Bool = false,
            participantGrid: Bool = false,
            draw: (CGContext) -> Void = { _ in }
        ) throws -> CGImage {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                throw TestImageError.contextUnavailable
            }
            context.setFillColor(CGColor(gray: sharedContentIsDark ? 0.95 : 0.1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            if participantGrid {
                for column in 0 ..< 2 {
                    for row in 0 ..< 2 {
                        context.setFillColor(CGColor(gray: 0.2 + CGFloat(column + row) * 0.18, alpha: 1))
                        context.fill(CGRect(x: 4 + column * 320, y: 24 + row * 156, width: 312, height: 150))
                    }
                }
            }
            if let sharedContentRect {
                context.setFillColor(CGColor(gray: sharedContentIsDark ? 0.1 : 0.95, alpha: 1))
                context.addPath(CGPath(
                    roundedRect: sharedContentRect,
                    cornerWidth: cornerRadius,
                    cornerHeight: cornerRadius,
                    transform: nil
                ))
                context.fillPath()
            }
            draw(context)
            guard let image = context.makeImage() else { throw TestImageError.imageUnavailable }
            return image
        }
    }

    struct AutomaticScreenshotFrameProcessorTests {
        @Test
        func stabilizesNearbyStraightAndRoundedDetections() async {
            let processor = AutomaticScreenshotFrameProcessor()
            let imageSize = CGSize(width: 3200, height: 2000)
            let straightRegion = CGRect(x: 400, y: 280, width: 2590, height: 1465)
            let roundedRegion = CGRect(x: 430, y: 295, width: 2530, height: 1435)

            #expect(await processor.stabilizedSharedContentRegion(straightRegion, imageSize: imageSize) == straightRegion)
            #expect(await processor.stabilizedSharedContentRegion(roundedRegion, imageSize: imageSize) == straightRegion)
        }

        @Test
        func adoptsMaterialRegionAndResolutionChanges() async {
            let processor = AutomaticScreenshotFrameProcessor()
            let imageSize = CGSize(width: 1000, height: 800)
            let initialRegion = CGRect(x: 100, y: 100, width: 800, height: 600)
            let movedRegion = CGRect(x: 130, y: 100, width: 770, height: 600)
            let resizedRegion = CGRect(x: 260, y: 200, width: 1540, height: 1200)

            _ = await processor.stabilizedSharedContentRegion(initialRegion, imageSize: imageSize)
            #expect(await processor.stabilizedSharedContentRegion(movedRegion, imageSize: imageSize) == movedRegion)
            #expect(await processor.stabilizedSharedContentRegion(
                resizedRegion,
                imageSize: CGSize(width: 2000, height: 1600)
            ) == resizedRegion)
        }

        @Test
        func retainsRegionForOneDetectionMissThenFallsBack() async {
            let processor = AutomaticScreenshotFrameProcessor()
            let imageSize = CGSize(width: 1000, height: 800)
            let region = CGRect(x: 100, y: 100, width: 800, height: 600)

            _ = await processor.stabilizedSharedContentRegion(region, imageSize: imageSize)
            #expect(await processor.stabilizedSharedContentRegion(nil, imageSize: imageSize) == region)
            #expect(await processor.stabilizedSharedContentRegion(nil, imageSize: imageSize) == nil)

            _ = await processor.stabilizedSharedContentRegion(region, imageSize: imageSize)
            #expect(await processor.stabilizedSharedContentRegion(
                nil,
                imageSize: CGSize(width: 2000, height: 1600)
            ) == nil)
        }

        @Test
        func resetDiscardsStableRegion() async {
            let processor = AutomaticScreenshotFrameProcessor()
            let imageSize = CGSize(width: 1000, height: 800)
            let initialRegion = CGRect(x: 100, y: 100, width: 800, height: 600)
            let nearbyRegion = CGRect(x: 110, y: 105, width: 780, height: 590)

            _ = await processor.stabilizedSharedContentRegion(initialRegion, imageSize: imageSize)
            await processor.resetSharedContentRegion()

            #expect(await processor.stabilizedSharedContentRegion(nearbyRegion, imageSize: imageSize) == nearbyRegion)
        }

        @Test
        func resetDuringDetectionDiscardsStaleRegion() async throws {
            let imageSize = CGSize(width: 100, height: 80)
            let image = try makeSolidImage(width: Int(imageSize.width), height: Int(imageSize.height))
            let staleRegion = CGRect(x: 10, y: 10, width: 80, height: 60)
            let gate = SharedContentRegionDetectionGate(result: staleRegion)
            let processor = AutomaticScreenshotFrameProcessor(detectSharedContentRegion: { image in
                await gate.detect(in: image)
            })
            let task = Task {
                await processor.prepare(
                    image,
                    detectsChangesInSharedContentOnly: true,
                    cropsToSharedContent: true
                )
            }

            await gate.waitUntilStarted()
            await processor.resetSharedContentRegion()
            await gate.resume()
            _ = await task.value

            #expect(await processor.stabilizedSharedContentRegion(nil, imageSize: imageSize) == nil)
        }

        @Test(arguments: [
            (false, false, false, false),
            (true, false, true, false),
            (false, true, false, true),
            (true, true, true, true),
        ])
        func settingsKeepOriginalImageAndRecordCropRectOnlyWhenEnabled(
            detectsChangesInSharedContentOnly: Bool,
            cropsToSharedContent: Bool,
            expectsSharedContentFingerprint: Bool,
            expectsCropRect: Bool
        ) async throws {
            let fullImage = try makeSolidImage(width: 100, height: 80)
            let detectedRegion = CGRect(x: 10, y: 16, width: 60, height: 40)
            let processor = AutomaticScreenshotFrameProcessor(detectSharedContentRegion: { _ in detectedRegion })

            let prepared = try #require(await processor.prepare(
                fullImage,
                detectsChangesInSharedContentOnly: detectsChangesInSharedContentOnly,
                cropsToSharedContent: cropsToSharedContent
            ))

            #expect(prepared.imageToEncode.width == fullImage.width)
            #expect(prepared.imageToEncode.height == fullImage.height)
            #expect(prepared.fingerprintsSharedContent == expectsSharedContentFingerprint)
            if expectsCropRect {
                let expectedCrop = try #require(ScreenshotCropRect(
                    pixelRect: detectedRegion,
                    imageSize: CGSize(width: 100, height: 80)
                ))
                #expect(prepared.cropRect == expectedCrop)
            } else {
                #expect(prepared.cropRect == nil)
            }
        }

        @Test
        func missingSharedContentKeepsOriginalImageWithoutCropRect() async throws {
            let fullImage = try makeSolidImage(width: 100, height: 80)
            let processor = AutomaticScreenshotFrameProcessor(detectSharedContentRegion: { _ in nil })
            let prepared = try #require(await processor.prepare(
                fullImage,
                detectsChangesInSharedContentOnly: true,
                cropsToSharedContent: true
            ))

            #expect(prepared.imageToEncode.width == fullImage.width)
            #expect(prepared.imageToEncode.height == fullImage.height)
            #expect(!prepared.fingerprintsSharedContent)
            #expect(prepared.cropRect == nil)
        }

        @Test
        func screenshotCropRectValidatesAndCropsNormalizedCoordinates() throws {
            #expect(ScreenshotCropRect(x: 0, y: 0, width: 1, height: 1) == nil)
            #expect(ScreenshotCropRect(x: -0.1, y: 0, width: 0.5, height: 0.5) == nil)
            #expect(ScreenshotCropRect(x: 0.6, y: 0, width: 0.5, height: 0.5) == nil)
            #expect(ScreenshotCropRect(x: 0.1, y: 0.1, width: 0, height: 0.5) == nil)
            #expect(ScreenshotCropRect(x: .nan, y: 0.1, width: 0.5, height: 0.5) == nil)

            let rect = try #require(ScreenshotCropRect(
                pixelRect: CGRect(x: 20, y: 10, width: 60, height: 40),
                imageSize: CGSize(width: 100, height: 80)
            ))
            #expect(rect.pixelRect(in: CGSize(width: 200, height: 160)) == CGRect(x: 40, y: 20, width: 120, height: 80))

            let source = try makeSolidImage(width: 200, height: 160)
            let cropped = try #require(rect.cropping(source))
            #expect(cropped.width == 120)
            #expect(cropped.height == 80)
        }

        @Test(arguments: [
            (CGRect?.some(CGRect(x: 10, y: 10, width: 80, height: 60)), true),
            (CGRect?.none, false),
        ])
        func preparedFrameRecordsWhetherFingerprintCoversDetectedCrop(
            detectedRegion: CGRect?,
            expectsSharedContent: Bool
        ) async throws {
            let processor = AutomaticScreenshotFrameProcessor(detectSharedContentRegion: { _ in detectedRegion })
            let prepared = try await processor.prepare(
                makeSolidImage(width: 100, height: 80),
                detectsChangesInSharedContentOnly: true,
                cropsToSharedContent: false
            )

            #expect(try #require(prepared).fingerprintsSharedContent == expectsSharedContent)
        }

        @Test
        func wholeScreenFallbackIsSavedOnceTheSettleTrackerTriggers() throws {
            let image = try makeSolidImage(width: 100, height: 80)
            let fingerprint = ScreenshotFingerprint(width: 1, height: 1, pixels: [0])
            let frame = PreparedScreenshotFrame(
                imageToEncode: image,
                fingerprint: fingerprint,
                fingerprintsSharedContent: false,
                screenFingerprint: fingerprint
            )

            // The last saved crop does not apply to a whole-screen fingerprint.
            #expect(frame.shouldSave(after: fingerprint, changeThresholdRatio: 0.05))
        }

        @Test
        func detectedCropIsComparedWithLastSavedCrop() throws {
            let image = try makeSolidImage(width: 100, height: 80)
            let fingerprint = ScreenshotFingerprint(width: 1, height: 1, pixels: [0])
            let frame = PreparedScreenshotFrame(
                imageToEncode: image,
                fingerprint: fingerprint,
                fingerprintsSharedContent: true,
                screenFingerprint: fingerprint
            )

            #expect(frame.shouldSave(after: nil, changeThresholdRatio: 0.05))
            #expect(!frame.shouldSave(after: fingerprint, changeThresholdRatio: 0.05))
            #expect(frame.shouldSave(
                after: ScreenshotFingerprint(width: 1, height: 1, pixels: [255]),
                changeThresholdRatio: 0.05
            ))
        }

        @Test
        func savedImageKeepsCaptureResolution() async throws {
            let image = try makeSolidImage(width: 3456, height: 2234)
            let encoded = try #require(await AutomaticScreenshotFrameProcessor.encode(image))
            let size = try #require(ImageEncoder.pixelSize(of: encoded.data))
            #expect(size.width == image.width)
            #expect(size.height == image.height)
        }

        private func makeSolidImage(width: Int, height: Int) throws -> CGImage {
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            guard let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let image = context.makeImage() else {
                throw TestImageError.imageUnavailable
            }
            return image
        }
    }

    private actor SharedContentRegionDetectionGate {
        private let result: CGRect?
        private var detectionContinuation: CheckedContinuation<CGRect?, Never>?
        private var startWaiters: [CheckedContinuation<Void, Never>] = []

        init(result: CGRect?) {
            self.result = result
        }

        func detect(in _: CGImage) async -> CGRect? {
            startWaiters.forEach { $0.resume() }
            startWaiters.removeAll()
            return await withCheckedContinuation { continuation in
                detectionContinuation = continuation
            }
        }

        func waitUntilStarted() async {
            guard detectionContinuation == nil else { return }
            await withCheckedContinuation { continuation in
                startWaiters.append(continuation)
            }
        }

        func resume() {
            detectionContinuation?.resume(returning: result)
            detectionContinuation = nil
        }
    }

    private enum TestImageError: Error {
        case contextUnavailable
        case imageUnavailable
    }
#endif
