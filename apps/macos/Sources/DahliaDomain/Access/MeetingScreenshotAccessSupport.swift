import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Resolves and transparently crops stored screenshots for `MeetingAccessStore`.
enum MeetingScreenshotAccessSupport {
    static func referenceSelection(in db: Database) throws -> String {
        let columns = try db.columns(in: "meeting_images").map(\.name)
        return columns.contains("localReference")
            ? "coalesce(meeting_images.localReference, meeting_images.remoteReference) AS remoteReference"
            : columns.contains("remoteReference") ? "meeting_images.remoteReference" : "NULL AS remoteReference"
    }

    static func cropRectSelection(in db: Database) throws -> String {
        let columns = try db.columns(in: "meeting_images").map(\.name)
        return columns.contains("cropRect") ? "meeting_images.cropRect" : "NULL AS cropRect"
    }

    static func encodedScreenshot(
        _ payload: ScreenshotPayload,
        workspaceID: UUID,
        screenshotCache: ScreenshotFileStore?,
        textResolver: (@Sendable (UUID, TextBrokerRequest) throws -> Data)?,
        imageResolver: @Sendable (UUID, UUID, UUID) throws -> Data,
        originalFilePath: (String?, UUID?) -> String?
    ) throws -> MeetingScreenshotImage {
        let meetingID = payload.metadata.meetingID
        let cropRect = payload.metadata.cropRect?.validated
        var imageData = payload.imageData
        var isAlreadyCropped = false
        if imageData == nil, let json = payload.remoteReference,
           let source = try? JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(json.utf8)),
           source.fileId == payload.fileId {
            _ = try? textResolver?(workspaceID, .init(touchingFile: payload.fileId, meetingId: meetingID))
            if let cropRect {
                let expectedHash = cropRect.sourceHash(for: source.contentHash)
                if let cached = try? screenshotCache?.read(source, variant: .cropped, expectedSourceHash: expectedHash)?.data {
                    imageData = cached
                    isAlreadyCropped = true
                } else {
                    imageData = try? screenshotCache?.read(source, variant: .original)?.data
                }
            } else {
                imageData = try? screenshotCache?.read(source, variant: .original)?.data
            }
        }
        if imageData == nil {
            imageData = try imageResolver(workspaceID, meetingID, payload.metadata.id)
            // The app broker resolves through ScreenshotContentProvider.content(id:), which already applies cropRect.
            isAlreadyCropped = true
        }
        guard var resolvedImageData = imageData else { throw MeetingAccessError.screenshotUnavailable }
        if !isAlreadyCropped, let cropRect, let cropped = ImageEncoder.cropped(resolvedImageData, to: cropRect) {
            resolvedImageData = cropped.data
        }
        guard let mimeType = ImageEncoder.mimeType(for: resolvedImageData) else {
            throw MeetingAccessError.screenshotEncodingFailed
        }
        let metadata = MeetingScreenshotMetadata(
            id: payload.metadata.id,
            meetingID: meetingID,
            capturedAt: payload.metadata.capturedAt,
            elapsedSeconds: payload.metadata.elapsedSeconds,
            timestamp: payload.metadata.timestamp,
            mimeType: mimeType,
            isReferencedInSummary: payload.metadata.isReferencedInSummary,
            detectedText: payload.metadata.detectedText,
            caption: payload.metadata.caption,
            // The app may have migrated a legacy image into the file store while resolving it.
            filePath: payload.metadata.filePath ?? originalFilePath(payload.remoteReference, payload.fileId),
            cropRect: cropRect
        )
        return MeetingScreenshotImage(metadata: metadata, imageData: resolvedImageData, mimeType: mimeType)
    }
}
