import Foundation

package struct FileMetadata: Codable, Equatable, Sendable {
    package enum Source: String, Codable, Sendable { case upload, screenshot }
    package var source: Source
    package var width: Int?
    package var height: Int?
    package var ocrText: String?
    package var caption: String?

    package enum CodingKeys: String, CodingKey {
        case source, width, height, caption
        case ocrText = "ocr_text"
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(source, forKey: .source)
        try container.encodeIfPresent(width, forKey: .width)
        try container.encodeIfPresent(height, forKey: .height)
        try container.encode(ocrText, forKey: .ocrText)
        try container.encode(caption, forKey: .caption)
    }

    package init(
        source: Source,
        width: Int? = nil,
        height: Int? = nil,
        ocrText: String? = nil,
        caption: String? = nil
    ) {
        self.source = source
        self.width = width
        self.height = height
        self.ocrText = ocrText
        self.caption = caption
    }
}

/// Attributes retained independently of the downloadable OCR/caption body.
package struct FileStorageMetadata: Codable, Equatable, Sendable {
    package var source: FileMetadata.Source
    package var width: Int?
    package var height: Int?
    /// Set by Server image analysis only when a screenshot has no shared material; such screenshots are not summary input.
    package var informativeReason: String?
    /// Normalized crop rectangle (`0...1`, top-left origin) applied transparently when viewing or using the screenshot.
    package var cropRect: ScreenshotCropRect?

    package init(
        source: FileMetadata.Source,
        width: Int? = nil,
        height: Int? = nil,
        informativeReason: String? = nil,
        cropRect: ScreenshotCropRect? = nil
    ) {
        self.source = source
        self.width = width
        self.height = height
        self.informativeReason = informativeReason
        self.cropRect = cropRect
    }
}
