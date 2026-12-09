import Foundation

/// スクリーンショットを表す 値。
package struct MeetingScreenshotRecord: Codable, Sendable {
    package var id: UUID
    package var fileId: UUID?
    package var meetingId: UUID
    package var sessionId: UUID?
    package var capturedAt: Date
    package var imageData: Data?
    package var mimeType: String
    package var ocrText: String?
    package var caption: String?
    package var contentHash: String?
    package var contentLength: Int?
    package var pixelWidth: Int?
    package var pixelHeight: Int?
    package var cropRect: ScreenshotCropRect?
    package var remoteReference: String?
    package var localReference: String?

    package var localSource: ScreenshotRemoteReference? {
        guard let localReference else { return nil }
        return try? JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(localReference.utf8))
    }

    package func metadataOnly() -> Self {
        var result = self
        result.imageData = nil
        result.contentLength = contentLength ?? imageData?.count
        return result
    }

    package var originalFileId: UUID { fileId ?? id }

    package init(
        id: UUID,
        fileId: UUID? = nil,
        meetingId: UUID,
        sessionId: UUID? = nil,
        capturedAt: Date,
        imageData: Data? = nil,
        mimeType: String,
        ocrText: String? = nil,
        caption: String? = nil,
        contentHash: String? = nil,
        contentLength: Int? = nil,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        cropRect: ScreenshotCropRect? = nil,
        remoteReference: String? = nil,
        localReference: String? = nil
    ) {
        self.id = id
        self.fileId = fileId
        self.meetingId = meetingId
        self.sessionId = sessionId
        self.capturedAt = capturedAt
        self.imageData = imageData
        self.mimeType = mimeType
        self.ocrText = ocrText
        self.caption = caption
        self.contentHash = contentHash
        self.contentLength = contentLength
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.cropRect = cropRect
        self.remoteReference = remoteReference
        self.localReference = localReference
    }
}
