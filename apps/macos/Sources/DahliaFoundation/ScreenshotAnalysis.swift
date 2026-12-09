import Foundation

package struct ScreenshotAnalysis: Equatable, Sendable {
    package let screenshotID: UUID
    package let ocrText: String
    package let caption: String

    package static func normalizedOCRText(_ text: String) -> String {
        SyncValidationLimits.prefix(
            visibleText(text).trimmingCharacters(in: .whitespacesAndNewlines),
            maxCodePointCount: SyncValidationLimits.fileOCRText
        )
    }

    package static func normalizedCaption(_ text: String) -> String {
        SyncValidationLimits.prefix(
            visibleText(text)
                .split(whereSeparator: \.isNewline)
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines),
            maxCodePointCount: SyncValidationLimits.fileCaption
        )
    }

    /// A degenerate response can repeat control characters or terminal escape sequences up to the length limit.
    private static func visibleText(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.replacing(#/\u{1B}\[[0-?]*[ -\/]*[@-~]/#, with: "").unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x09, 0x0A, 0x0D: true
            case 0 ..< 0x20, 0x7F: false
            default: true
            }
        })
        return String(scalars)
    }

    package init(
        screenshotID: UUID,
        ocrText: String,
        caption: String
    ) {
        self.screenshotID = screenshotID
        self.ocrText = ocrText
        self.caption = caption
    }
}
