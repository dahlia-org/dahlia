import AppKit
import DahliaDomain
import DahliaFoundation
import Foundation
import UniformTypeIdentifiers

private actor ScreenshotPasteboardImageValidator {
    package func detectedMIMEType(for data: Data) -> String? {
        ImageEncoder.mimeType(for: data)
    }
}

@MainActor
package enum ScreenshotPasteboardWriter {
    private static let validator = ScreenshotPasteboardImageValidator()

    @discardableResult
    package static func write(
        _ screenshot: MeetingScreenshotRecord,
        to pasteboard: NSPasteboard = .general,
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider()
    ) async -> Bool {
        await write(screenshot, to: pasteboard, contentProvider: contentProvider) { data in
            await validator.detectedMIMEType(for: data)
        }
    }

    @discardableResult
    package static func write(
        _ screenshot: MeetingScreenshotRecord,
        to pasteboard: NSPasteboard,
        contentProvider: ScreenshotContentProvider = ScreenshotContentProvider(),
        detectMIMEType: (Data) async -> String?
    ) async -> Bool {
        let initialChangeCount = pasteboard.changeCount
        guard let screenshot = try? await contentProvider.resolved(screenshot),
              let imageData = screenshot.imageData, !imageData.isEmpty,
              let declaredContentType = contentType(for: screenshot.mimeType),
              let detectedMIMEType = await detectMIMEType(imageData),
              let detectedContentType = contentType(for: detectedMIMEType),
              declaredContentType == detectedContentType,
              pasteboard.changeCount == initialChangeCount else { return false }

        let item = NSPasteboardItem()
        guard item.setData(
            imageData,
            forType: NSPasteboard.PasteboardType(detectedContentType.identifier)
        ) else { return false }

        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    private static func contentType(for mimeType: String) -> UTType? {
        switch mimeType.lowercased() {
        case "image/png":
            .png
        case "image/jpeg", "image/jpg":
            .jpeg
        case "image/gif":
            .gif
        case "image/tiff":
            .tiff
        case "image/webp":
            .webP
        default:
            nil
        }
    }
}
