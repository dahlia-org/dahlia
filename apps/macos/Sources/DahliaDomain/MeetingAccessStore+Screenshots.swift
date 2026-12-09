import CryptoKit
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
import GRDBSQLite

extension MeetingAccessStore {
    public func screenshots(
        ids screenshotIDs: [UUID?],
        includeImages: Bool = true
    ) throws -> (list: ScreenshotList, images: [MeetingScreenshotImage]) {
        let requested = Array(Set(screenshotIDs.compactMap(\.self)))
        let (workspace, rows) = try readAccess.read { db in
            let workspace = try fetchWorkspace(in: db)
            return try (workspace, requested.isEmpty ? [] : screenshotImageRows(screenshotIDs: requested, includeImageData: includeImages, in: db))
        }
        let rowsByID = Dictionary(uniqueKeysWithValues: rows.map { ($0["id"] as UUID, $0) })
        var referencedIDsByMeeting: [UUID: Set<UUID>] = [:]
        for meetingID in Set(rows.map { $0["meetingId"] as UUID }) {
            referencedIDsByMeeting[meetingID] = try? referencedScreenshotIDs(meetingID: meetingID)
        }
        var screenshots: [MeetingScreenshotMetadata] = []
        var images: [MeetingScreenshotImage] = []
        var errors: [ScreenshotIDError] = []
        for (index, id) in screenshotIDs.enumerated() {
            guard let id else {
                errors.append(ScreenshotIDError(index: index, screenshotID: nil, error: .invalidID))
                continue
            }
            guard let row = rowsByID[id] else {
                errors.append(ScreenshotIDError(index: index, screenshotID: id, error: .notFound))
                continue
            }
            let meetingID: UUID = row["meetingId"]
            guard let referencedIDs = referencedIDsByMeeting[meetingID] else {
                errors.append(ScreenshotIDError(index: index, screenshotID: id, error: .unavailable))
                continue
            }
            let metadata = screenshotMetadata(from: row, referencedIDs: referencedIDs)
            guard includeImages else {
                screenshots.append(metadata)
                continue
            }
            let payload = ScreenshotPayload(
                fileId: row["fileId"], metadata: metadata, imageData: row["imageData"], remoteReference: row["remoteReference"]
            )
            do {
                let image = try encodedScreenshot(payload)
                screenshots.append(image.metadata)
                images.append(image)
            } catch let error as MeetingAccessError where error == .screenshotUnavailable || error == .screenshotEncodingFailed {
                errors.append(ScreenshotIDError(
                    index: index, screenshotID: id, error: error == .screenshotUnavailable ? .unavailable : .unreadable
                ))
            }
        }
        return (ScreenshotList(workspace: workspace, screenshots: screenshots, errors: errors), images)
    }

    private func encodedScreenshot(_ payload: ScreenshotPayload) throws -> MeetingScreenshotImage {
        let meetingID = payload.metadata.meetingID
        var imageData = payload.imageData
        if imageData == nil, let json = payload.remoteReference,
           let source = try? JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(json.utf8)),
           source.fileId == payload.fileId {
            _ = try? textResolver?(workspaceID, .init(touchingFile: payload.fileId, meetingId: meetingID))
            imageData = try? screenshotCache?.read(source, variant: .original)?.data
        }
        if imageData == nil {
            imageData = try imageResolver(workspaceID, meetingID, payload.metadata.id)
        }
        guard let imageData else { throw MeetingAccessError.screenshotUnavailable }
        guard let mimeType = ImageEncoder.mimeType(for: imageData) else {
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
            filePath: payload.metadata.filePath ?? originalFilePath(reference: payload.remoteReference, fileId: payload.fileId)
        )
        return MeetingScreenshotImage(metadata: metadata, imageData: imageData, mimeType: mimeType)
    }

    func meetingExists(id: UUID, in db: Database) throws -> Bool {
        try Bool.fetchOne(
            db,
            sql: "SELECT EXISTS(SELECT 1 FROM meetings WHERE id = ? AND workspace_id = ?)",
            arguments: [id, workspaceID]
        ) == true
    }

    private func screenshotImageRows(screenshotIDs: [UUID], includeImageData: Bool, in db: Database) throws -> [Row] {
        let referenceSelection = try Self.screenshotReferenceSelection(in: db)
        let placeholders = Array(repeating: "?", count: screenshotIDs.count).joined(separator: ", ")
        var arguments: StatementArguments = [workspaceID]
        arguments += StatementArguments(screenshotIDs)
        return try Row.fetchAll(
            db,
            sql: """
            SELECT
                meeting_images.id,
                meeting_images.meetingId,
                meeting_images.capturedAt,
                meeting_images.mimeType,
                meeting_images.ocrText,
                meeting_images.caption,
                meeting_images.fileId,
                \(includeImageData ? "meeting_images.imageData" : "NULL AS imageData"),
                \(referenceSelection),
                \(Self.elapsedSecondsSQL(timestampColumn: "meeting_images.capturedAt")) AS elapsedSeconds
            FROM meeting_images
            JOIN meetings ON meetings.id = meeting_images.meetingId
            LEFT JOIN recording_sessions AS sessions
              ON sessions.id = meeting_images.sessionId
             AND sessions.meetingId = meeting_images.meetingId
            WHERE meetings.workspace_id = ? AND meeting_images.id IN (\(placeholders))
            """,
            arguments: arguments
        )
    }

    static func screenshotReferenceSelection(in db: Database) throws -> String {
        let columns = try db.columns(in: "meeting_images").map(\.name)
        return columns.contains("localReference")
            ? "coalesce(meeting_images.localReference, meeting_images.remoteReference) AS remoteReference"
            : columns.contains("remoteReference") ? "meeting_images.remoteReference" : "NULL AS remoteReference"
    }

    func originalFilePath(reference: String?, fileId: UUID?) -> String? {
        guard let reference,
              let source = try? JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(reference.utf8)),
              source.fileId == fileId else { return nil }
        if let screenshotCache { return screenshotCache.existingOriginalFileURL(for: source)?.path }
        // The helper can start before the first capture creates the file index.
        guard readAccess.path != ":memory:" else { return nil }
        let directory = URL(filePath: readAccess.path).deletingLastPathComponent().appending(path: "FileStore")
        let url = directory.appending(path: source.cacheKey(variant: .original))
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url.path
    }

    private func screenshotMetadata(from row: Row, referencedIDs: Set<UUID>) -> MeetingScreenshotMetadata {
        let elapsed: Double = row["elapsedSeconds"]
        let id: UUID = row["id"]
        return MeetingScreenshotMetadata(
            id: id,
            meetingID: row["meetingId"],
            capturedAt: row["capturedAt"],
            elapsedSeconds: elapsed,
            timestamp: Self.timestamp(elapsedSeconds: elapsed),
            mimeType: row["mimeType"],
            isReferencedInSummary: referencedIDs.contains(id),
            detectedText: row["ocrText"],
            caption: row["caption"],
            filePath: originalFilePath(reference: row["remoteReference"], fileId: row["fileId"])
        )
    }

    private func referencedScreenshotIDs(meetingID: UUID) throws -> Set<UUID> {
        let data: Data?
        do {
            data = try readAccess.read { db in
                _ = try fetchWorkspace(in: db)
                guard try meetingExists(id: meetingID, in: db) else { throw MeetingAccessError.meetingNotFound }
                return try TextContentAccess.summary(meetingId: meetingID, in: db)?.document.data(using: .utf8)
            }
        } catch TextContentError.incomplete {
            // Reuse the existing meeting broker operation outside SQLite; image reads also need exact summary references.
            data = try meeting(id: meetingID).structuredSummary.map { try JSONEncoder().encode($0) }
        }
        guard let data, let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var ids: Set<UUID> = []
        Self.collectScreenshotIDs(in: root, into: &ids)
        return ids
    }

    private static func collectScreenshotIDs(in value: Any, into ids: inout Set<UUID>) {
        if let object = value as? [String: Any] {
            if let value = object["screenshot_id"] as? String, let id = UUID(uuidString: value) {
                ids.insert(id)
            }
            for child in object.values {
                collectScreenshotIDs(in: child, into: &ids)
            }
        } else if let array = value as? [Any] {
            for child in array {
                collectScreenshotIDs(in: child, into: &ids)
            }
        }
    }

}
