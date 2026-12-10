import DahliaFoundation
import Foundation

package struct ScreenshotSearchResult: Identifiable, Equatable, Sendable {
    package let id: UUID
    package let meetingID: UUID
    package let meetingTitle: String
    package let meetingDescription: String
    package let capturedAt: Date
    package let mimeType: String
    /// Lets the tile reuse the image cache before fetching. nil for rows without a stored file.
    package var contentHash: String?
    package var cropRect: ScreenshotCropRect?
    package let snippet: String

    package init(
        id: UUID,
        meetingID: UUID,
        meetingTitle: String,
        meetingDescription: String,
        capturedAt: Date,
        mimeType: String,
        contentHash: String? = nil,
        cropRect: ScreenshotCropRect? = nil,
        snippet: String
    ) {
        self.id = id
        self.meetingID = meetingID
        self.meetingTitle = meetingTitle
        self.meetingDescription = meetingDescription
        self.capturedAt = capturedAt
        self.mimeType = mimeType
        self.contentHash = contentHash
        self.cropRect = cropRect
        self.snippet = snippet
    }
}

package struct ScreenshotSearchCursor: Equatable, Sendable {
    package let indexRevision: Int
    package let offset: Int

    package init(
        indexRevision: Int,
        offset: Int
    ) {
        self.indexRevision = indexRevision
        self.offset = offset
    }
}

package struct ScreenshotSearchPage: Equatable, Sendable {
    package let items: [ScreenshotSearchResult]
    package let nextCursor: ScreenshotSearchCursor?
    package let replacesResults: Bool

    package init(
        items: [ScreenshotSearchResult],
        nextCursor: ScreenshotSearchCursor? = nil,
        replacesResults: Bool
    ) {
        self.items = items
        self.nextCursor = nextCursor
        self.replacesResults = replacesResults
    }
}
