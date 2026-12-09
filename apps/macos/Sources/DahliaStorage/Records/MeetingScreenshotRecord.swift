import DahliaFoundation
import Foundation
import GRDB

extension MeetingScreenshotRecord: FetchableRecord, PersistableRecord {
    package static let databaseTableName = "meeting_images"

    package static let metadataSelection = """
    id, fileId, meetingId, sessionId, capturedAt, NULL AS imageData, mimeType, ocrText, caption,
    contentHash, contentLength, pixelWidth, pixelHeight, cropRect, remoteReference, localReference
    """

    package static func fetchOne(_ db: Database, key: UUID) throws -> Self? {
        try fetchOne(db, sql: "SELECT * FROM meeting_images WHERE id = ?", arguments: [key])
    }

    package func insert(_ db: Database) throws {
        guard imageData == nil, localReference != nil || remoteReference != nil,
              let contentHash, let contentLength,
              let workspaceId = try MeetingRecord.fetchOne(db, key: meetingId)?.workspaceId else {
            throw ScreenshotContentError.unavailable
        }
        if try FileRecord.fetchOne(db, key: originalFileId) == nil {
            try FileRecord(
                id: originalFileId,
                workspaceId: workspaceId,
                size: Int64(contentLength),
                contentType: mimeType,
                checksum: "SHA-256:" + contentHash,
                name: "capture.\(mimeType.split(separator: "/").last ?? "bin")",
                metadata: FileStorageMetadata(
                    source: .screenshot,
                    width: pixelWidth,
                    height: pixelHeight,
                    cropRect: cropRect?.validated
                ),
                createdAt: capturedAt,
                updatedAt: capturedAt,
                localReference: localReference,
                remoteReference: remoteReference
            ).insert(db)
            try FileTextBodyRecord(fileId: originalFileId, ocrText: ocrText, caption: caption).insert(db)
        }
        try MeetingAttachmentRecord(
            id: id,
            meetingId: meetingId,
            fileId: originalFileId,
            capturedAt: capturedAt,
            sessionId: sessionId,
            createdAt: capturedAt
        ).insert(db)
    }

    package func update(_ db: Database) throws {
        guard var file = try FileRecord.fetchOne(db, key: originalFileId) else { throw ScreenshotContentError.deleted }
        try FileTextBodyRecord(fileId: originalFileId, ocrText: ocrText, caption: caption).save(db)
        file.metadata.cropRect = cropRect?.validated
        file.updatedAt = Date()
        try file.update(db)
    }
}
