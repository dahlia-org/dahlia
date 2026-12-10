import CoreGraphics
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Owns image file persistence and retrieval; audio and transcript persistence never wait on this service.
package actor ScreenshotContentProvider {
    private let errorReporter: (any ErrorReporting)?

    package func report(_ error: any Error, source: String) {
        AppLogger(category: "ScreenshotContent").error("\(source): \(AppLogger.fields(error))")
        errorReporter?.capture(error, source: source)
    }

    package var localConversionTask: Task<Void, Never>?
    private var database: (any WriteDatabase)?
    private let cache: ScreenshotFileStore?
    private var stores: [ObjectIdentifier: (database: any WriteDatabase, files: ScreenshotFileStore)] = [:]

    package init(database: (any WriteDatabase)? = nil, cache: ScreenshotFileStore? = nil, errorReporter: (any ErrorReporting)? = nil) {
        self.errorReporter = errorReporter
        self.database = database
        self.cache = cache
    }

    package func configure(dbQueue: any WriteDatabase, preferences: PreferencesStore) async {
        database = dbQueue
        do {
            let workspaceIds = try await dbQueue.read { db in
                try UUID.fetchAll(db, sql: "SELECT id FROM workspaces")
            }
            for workspaceId in workspaceIds {
                do {
                    try await migrateLegacyImages(workspaceId: workspaceId, dbQueue: dbQueue)
                } catch {
                    report(error, source: "screenshotFileMigration")
                }
            }
        } catch {
            report(error, source: "screenshotFileMigration")
        }
        await startLocalScreenshotConversionIfNeeded(dbQueue: dbQueue, preferences: preferences)
    }

    package func stop() async {
        let task = localConversionTask
        task?.cancel()
        await task?.value
        localConversionTask = nil
    }

    package func fileStore(for dbQueue: any WriteDatabase) throws -> ScreenshotFileStore {
        if let cache { return cache }
        let key = dbQueue.identity
        if let entry = stores[key] { return entry.files }
        let directory = dbQueue.path == ":memory:"
            ? FileManager.default.temporaryDirectory.appending(path: "dahlia-images-\(UUID().uuidString)")
            : URL(filePath: dbQueue.path).deletingLastPathComponent().appending(path: "FileStore")
        let files = try ScreenshotFileStore(directory: directory)
        stores[key] = (dbQueue, files)
        return files
    }

    /// Cache hits may skip image I/O, but must still belong to the current Workspace and file.
    package func isAvailable(id: UUID, workspaceID: UUID, contentHash: String, dbQueue: any WriteDatabase) async throws -> Bool {
        try await dbQueue.read { db in
            guard let screenshot = try MeetingScreenshotRecord.fetchOne(db, key: id),
                  try MeetingRecord.fetchOne(db, key: screenshot.meetingId)?.workspaceId == workspaceID,
                  let file = try FileRecord.fetchOne(db, key: screenshot.originalFileId),
                  file.workspaceId == workspaceID, file.contentHash == contentHash else { return false }
            guard let reference = file.localReference ?? file.remoteReference else {
                return try Bool
                    .fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM file_migration_content WHERE fileId = ?)", arguments: [file.id]) == true
            }
            let source = try JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(reference.utf8))
            return source.fileId == file.id && source.contentHash == contentHash
        }
    }

    package func content(
        id: UUID,
        variant: ScreenshotVariant = .original,
        applyingCrop: Bool = true,
        dbQueue: (any WriteDatabase)? = nil
    ) async throws -> ScreenshotContent {
        guard let dbQueue = dbQueue ?? database else { throw ScreenshotContentError.unavailable }
        return try await fileContent(variant: variant, dbQueue: dbQueue, recordAccess: true, applyingCrop: applyingCrop) { db in
            guard let record = try MeetingScreenshotRecord.fetchOne(db, key: id) else { throw ScreenshotContentError.deleted }
            return record.originalFileId
        }
    }

    package func fileContent(
        id: UUID,
        variant: ScreenshotVariant = .original,
        dbQueue: any WriteDatabase,
        recordAccess: Bool = true
    ) async throws -> ScreenshotContent {
        try await fileContent(variant: variant, dbQueue: dbQueue, recordAccess: recordAccess, applyingCrop: false) { _ in id }
    }

    private struct FileSnapshot {
        package let file: FileRecord
        package let migratedBytes: Data?
        package let source: ScreenshotRemoteReference?

        package init(file: FileRecord, migratedBytes: Data? = nil, source: ScreenshotRemoteReference? = nil) {
            self.file = file
            self.migratedBytes = migratedBytes
            self.source = source
        }
    }

    /// Reads everything the request needs in one read transaction before the file read, and checks once afterward that
    /// the file was not deleted or re-pointed meanwhile. This provider is serial, so each saved read shortens every
    /// queued thumbnail's wait. Only files on this Mac are read; an image a Dahlia Server held alone is unavailable.
    private func fileContent(
        variant: ScreenshotVariant,
        dbQueue: any WriteDatabase,
        recordAccess: Bool,
        applyingCrop: Bool,
        fileID: @escaping @Sendable (Database) throws -> UUID
    ) async throws -> ScreenshotContent {
        // Requests from cells that scrolled away are cancelled; drop them before reading or making a thumbnail.
        try Task.checkCancellation()
        let snapshot = try await dbQueue.read { db in
            let id = try fileID(db)
            guard let file = try FileRecord.fetchOne(db, key: id) else { throw ScreenshotContentError.deleted }
            if let bytes = try Data.fetchOne(db, sql: "SELECT imageData FROM file_migration_content WHERE fileId = ?", arguments: [id]) {
                return FileSnapshot(file: file, migratedBytes: bytes, source: nil)
            }
            guard let reference = file.localReference ?? file.remoteReference else { throw ScreenshotContentError.unavailable }
            let source = try JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(reference.utf8))
            return FileSnapshot(file: file, migratedBytes: nil, source: source)
        }
        let file = snapshot.file
        let cropRect = applyingCrop ? file.metadata.cropRect?.validated : nil
        if let bytes = snapshot.migratedBytes {
            if let cropRect, let cropped = ImageEncoder.cropped(bytes, to: cropRect) {
                return ScreenshotContent(data: cropped.data, mimeType: cropped.mimeType, variant: .cropped)
            }
            return ScreenshotContent(data: bytes, mimeType: file.contentType, variant: .original)
        }
        guard let source = snapshot.source, source.fileId == file.id, source.contentHash == file.contentHash else {
            throw ScreenshotContentError.authorizationRequired
        }
        let files = try fileStore(for: dbQueue)
        let content = try Self.readStoredContent(
            variant: variant,
            cropRect: cropRect,
            source: source,
            files: files,
            recordAccess: recordAccess
        )
        try Task.checkCancellation()
        let unchanged = try await dbQueue.read { db in
            let current = try FileRecord.fetchOne(db, key: file.id)
            return current?.localReference == file.localReference
                && current?.remoteReference == file.remoteReference
                && (!applyingCrop || current?.metadata.cropRect == file.metadata.cropRect)
        }
        guard unchanged else { throw ScreenshotContentError.deleted }
        return content
    }

    package nonisolated static func readStoredContent(
        variant: ScreenshotVariant,
        cropRect: ScreenshotCropRect?,
        source: ScreenshotRemoteReference,
        files: ScreenshotFileStore,
        recordAccess: Bool
    ) throws -> ScreenshotContent {
        let effectiveSourceHash = cropRect?.sourceHash(for: source.contentHash) ?? source.contentHash
        if variant == .thumbnail {
            if let thumbnail = try files.read(
                source, variant: .thumbnail, expectedSourceHash: effectiveSourceHash, recordAccess: recordAccess
            ) {
                return thumbnail
            }
            guard let original = try files.read(source, variant: .original, recordAccess: recordAccess) else {
                throw ScreenshotContentError.unavailable
            }
            try Task.checkCancellation()
            return storedThumbnail(
                of: original, cropRect: cropRect, source: source, sourceHash: effectiveSourceHash, files: files
            )
        }
        if let cropRect {
            if let cropped = try files.read(
                source, variant: .cropped, expectedSourceHash: effectiveSourceHash, recordAccess: recordAccess
            ) {
                return cropped
            }
            guard let original = try files.read(source, variant: .original, recordAccess: recordAccess) else {
                throw ScreenshotContentError.unavailable
            }
            try Task.checkCancellation()
            return try storedCropped(
                of: original, cropRect: cropRect, source: source, sourceHash: effectiveSourceHash, files: files
            )
        }
        guard let original = try files.read(source, variant: .original, recordAccess: recordAccess) else {
            throw ScreenshotContentError.unavailable
        }
        return original
    }

    /// Keeps a small copy of a local original, so a grid revisit reads tens of kilobytes instead of the whole original.
    /// The copy is checked against the original's hash (and crop coordinates) on read; if it cannot be made, the original is returned.
    /// `thumb_480` is the list variant with a long edge of at most 480 px (docs/spec/shared/sync.md).
    package nonisolated static let thumbnailLongEdge = 480

    package nonisolated static func storedThumbnail(
        of original: ScreenshotContent,
        cropRect: ScreenshotCropRect? = nil,
        source: ScreenshotRemoteReference,
        sourceHash: String? = nil,
        files: ScreenshotFileStore
    ) -> ScreenshotContent {
        let image: CGImage? = if let cropRect {
            CGImageDecoder.decode(original.data)
                .flatMap { cropRect.cropping($0) }
                .map { ImageEncoder.downscaled($0, maxLongEdge: thumbnailLongEdge) }
        } else {
            CGImageDecoder.decode(original.data, maxPixelSize: thumbnailLongEdge)
        }
        guard let image,
              let data = ImageEncoder.encodeJPEG(image),
              let mimeType = ImageEncoder.mimeType(for: data) else { return original }
        let thumbnail = ScreenshotContent(data: data, mimeType: mimeType, variant: .thumbnail)
        // Saved here, in order with this actor's removals, so deleting a screenshot never leaves its copy behind.
        try? files.write(thumbnail, source: source, sourceHash: sourceHash, recordAccess: false)
        return thumbnail
    }

    /// Caches the cropped full-resolution variant derived from the untouched original image.
    package nonisolated static func storedCropped(
        of original: ScreenshotContent,
        cropRect: ScreenshotCropRect,
        source: ScreenshotRemoteReference,
        sourceHash: String,
        files: ScreenshotFileStore
    ) throws -> ScreenshotContent {
        guard let cropped = ImageEncoder.cropped(original.data, to: cropRect) else { throw ScreenshotContentError.integrityFailure }
        let content = ScreenshotContent(data: cropped.data, mimeType: cropped.mimeType, variant: .cropped)
        try files.write(content, source: source, sourceHash: sourceHash, recordAccess: false)
        return content
    }

    /// The helper reports use through the app; it never writes the file index itself.
    package func touch(fileId: UUID, meetingId: UUID, workspaceId: UUID, dbQueue: any WriteDatabase) async throws {
        let files = try fileStore(for: dbQueue)
        try Task.checkCancellation()
        try await dbQueue.read { db in
            guard let file = try FileRecord.fetchOne(db, key: fileId), file.workspaceId == workspaceId,
                  try Bool.fetchOne(db, sql: """
                  SELECT EXISTS(SELECT 1 FROM meeting_attachments a JOIN meetings m ON m.id = a.meetingId
                  WHERE a.meetingId = ? AND a.fileId = ? AND m.workspace_id = ?)
                  """, arguments: [meetingId, fileId, workspaceId]) == true,
                  let reference = file.localReference ?? file.remoteReference else { throw ScreenshotContentError.deleted }
            let source = try JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(reference.utf8))
            guard source.fileId == fileId, source.contentHash == file.contentHash else { throw ScreenshotContentError.authorizationRequired }
            try files.touch(source)
        }
    }

    package func resolved(_ record: MeetingScreenshotRecord, dbQueue: (any WriteDatabase)? = nil) async throws -> MeetingScreenshotRecord {
        if let imageData = record.imageData {
            if let cropRect = record.cropRect?.validated,
               let cropped = ImageEncoder.cropped(imageData, to: cropRect) {
                var result = record
                result.imageData = cropped.data
                result.mimeType = cropped.mimeType
                result.cropRect = nil
                return result
            }
            return record
        }
        let content = try await content(id: record.id, dbQueue: dbQueue)
        var result = record
        result.imageData = content.data
        result.mimeType = content.mimeType
        result.cropRect = nil
        return result
    }

    package func resolved(_ records: [MeetingScreenshotRecord], dbQueue: (any WriteDatabase)? = nil) async throws -> [MeetingScreenshotRecord] {
        var result: [MeetingScreenshotRecord] = []
        for record in records {
            try Task.checkCancellation()
            try await result.append(resolved(record, dbQueue: dbQueue))
        }
        return result
    }

}
