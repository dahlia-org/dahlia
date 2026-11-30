import CryptoKit
import DahliaMeetingAccess
import DahliaRuntimeSupport
import Foundation
import GRDB

enum BackupServiceError: LocalizedError, Equatable {
    case unresolvedAudio(Int)
    case invalidBackup
    case incompatibleFormat(Int)
    case newerSchema(String)
    case integrityCheckFailed(String)
    case restoreAlreadyPending
    case restoreTargetUnavailable
    case generationNotFound

    var errorDescription: String? {
        switch self {
        case let .unresolvedAudio(count):
            L10n.resolveUnprocessedRecordings(count)
        case .invalidBackup:
            L10n.selectedBackupInvalid
        case let .incompatibleFormat(version):
            L10n.backupFormatUnsupported(version)
        case let .newerSchema(identifier):
            L10n.backupSchemaNewer(identifier)
        case let .integrityCheckFailed(message):
            L10n.backupIntegrityCheckFailed(message)
        case .restoreAlreadyPending:
            L10n.backupRestoreAlreadyPending
        case .restoreTargetUnavailable:
            L10n.backupRestoreTargetUnavailable
        case .generationNotFound:
            L10n.backupGenerationMissing
        }
    }
}

struct PendingDatabaseRestore: Codable, Equatable, Sendable {
    let stagedFilename: String
    let sha256: String
    let requestedAt: Date
    let sourceMetadata: BackupMetadata
    let requests: [WorkspaceBackupRestoreRequest]
}

// Backup operations intentionally share one serialized filesystem/database owner.
// swiftlint:disable:next type_body_length
actor BackupService {
    static let metadataTableName = "dahlia_backup_metadata"
    static let backupDirectoryName = "Backups"
    static let transferDirectoryName = "BackupTransfers"
    static let restoreDirectoryName = "Restore"
    static let pendingRestoreFilename = "pending-restore.json"

    private let dbQueue: any DatabaseWriter
    private let backupDirectoryURL: URL
    private let transferDirectoryURL: URL
    private let restoreDirectoryURL: URL
    private let fileManager: FileManager
    private let appVersion: String
    private let appBuild: String

    init(
        dbQueue: any DatabaseWriter,
        applicationSupportURL: URL = DahliaApplicationSupport.currentDirectoryURL,
        fileManager: FileManager = .default,
        appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development",
        appBuild: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "development"
    ) {
        self.dbQueue = dbQueue
        backupDirectoryURL = applicationSupportURL.appending(path: Self.backupDirectoryName, directoryHint: .isDirectory)
        transferDirectoryURL = applicationSupportURL.appending(path: Self.transferDirectoryName, directoryHint: .isDirectory)
        restoreDirectoryURL = applicationSupportURL.appending(path: Self.restoreDirectoryName, directoryHint: .isDirectory)
        self.fileManager = fileManager
        self.appVersion = appVersion
        self.appBuild = appBuild
    }

    func listGenerations() throws -> [BackupGeneration] {
        try ensureDirectory(backupDirectoryURL)
        return try fileManager.contentsOfDirectory(
            at: backupDirectoryURL,
            includingPropertiesForKeys: [.fileSizeKey, .creationDateKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )
        .filter { BackupArchive.isBackupFile($0) }
        .compactMap { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard values?.isRegularFile == true, values?.isSymbolicLink != true else { return nil }
            do {
                let metadata = try Self.readMetadata(at: url, validateIntegrity: false, scratchDirectory: transferDirectoryURL)
                return BackupGeneration(
                    fileURL: url,
                    metadata: metadata,
                    fileSize: Int64(values?.fileSize ?? 0),
                    validationError: nil
                )
            } catch {
                return BackupGeneration(
                    fileURL: url,
                    metadata: nil,
                    fileSize: Int64(values?.fileSize ?? 0),
                    validationError: error.localizedDescription
                )
            }
        }
        .sorted { lhs, rhs in
            (lhs.metadata?.createdAt ?? .distantPast) > (rhs.metadata?.createdAt ?? .distantPast)
        }
    }

    func preflightItems(workspaceId: UUID? = nil) throws -> [BackupPreflightItem] {
        try dbQueue.read { db in
            var sql = """
            SELECT recording_sessions.id AS sessionId,
                   recording_sessions.meetingId,
                   meetings.workspace_id,
                   meetings.name AS meetingName,
                   recording_sessions.startedAt,
                   recording_sessions.endedAt,
                   recording_sessions.batchLastAttemptAt,
                   recording_sessions.batchLastError,
                   recording_sessions.batchFailureKind,
                   NOT EXISTS (
                       SELECT 1 FROM recording_audio_segments AS candidate
                       WHERE candidate.recordingSessionId = recording_sessions.id
                         AND (
                             candidate.state != ?
                             OR candidate.purgedAt IS NOT NULL
                             OR NOT EXISTS (
                                 SELECT 1 FROM recording_audio_segment_ranges AS candidateRanges
                                 WHERE candidateRanges.audioSegmentId = candidate.id
                             )
                         )
                   ) AS hasCompleteAudio
            FROM recording_sessions
            JOIN meetings ON meetings.id = recording_sessions.meetingId
            WHERE recording_sessions.transcriptionMode = ?
              AND recording_sessions.batchCompletedAt IS NULL
              AND recording_sessions.batchDiscardedAt IS NULL
              AND EXISTS (
                  SELECT 1 FROM recording_audio_segments
                  WHERE recording_audio_segments.recordingSessionId = recording_sessions.id
                    AND recording_audio_segments.state != ?
              )
            """
            var arguments: StatementArguments = [
                RecordingAudioSegmentState.ready.rawValue,
                TranscriptionMode.batch.rawValue,
                RecordingAudioSegmentState.purged.rawValue,
            ]
            if let workspaceId {
                sql += " AND meetings.workspace_id = ?"
                arguments += [workspaceId]
            }
            sql += " ORDER BY recording_sessions.startedAt ASC"
            let rows = try Row.fetchAll(
                db,
                sql: sql,
                arguments: arguments
            )
            return rows.map { row in
                let endedAt: Date? = row["endedAt"]
                let attemptedAt: Date? = row["batchLastAttemptAt"]
                let failure: String? = row["batchLastError"]
                let failureKind: BatchFailureKind? = row["batchFailureKind"]
                let hasCompleteAudio: Bool = row["hasCompleteAudio"]
                let state: BackupPreflightItem.State = if endedAt == nil {
                    .recording
                } else if failureKind == .transcriptionInterrupted {
                    .interrupted
                } else if failure?.nilIfBlank != nil {
                    .failed
                } else if attemptedAt == nil {
                    .awaitingConfirmation
                } else {
                    .processing
                }
                return BackupPreflightItem(
                    sessionId: row["sessionId"],
                    meetingId: row["meetingId"],
                    workspaceId: row["workspace_id"],
                    meetingName: (row["meetingName"] as String).nilIfBlank ?? L10n.untitledMeeting,
                    startedAt: row["startedAt"],
                    state: state,
                    failureMessage: failure,
                    canTranscribe: hasCompleteAudio
                        && failureKind != .recordingRecovery
                        && failureKind != .recordingAudioPermanent
                )
            }
        }
    }

    func hasProcessingAudio() throws -> Bool {
        try dbQueue.read { db in
            try Bool.fetchOne(db, sql: """
            SELECT EXISTS(
                SELECT 1 FROM recording_sessions
                WHERE transcriptionMode = ? AND batchDiscardedAt IS NULL
                  AND batchLastAttemptAt IS NOT NULL AND batchLastError IS NULL AND batchFailureKind IS NULL
                  AND (batchCompletedAt IS NULL OR batchLastAttemptAt > batchCompletedAt)
                  AND EXISTS (
                    SELECT 1 FROM recording_audio_segments
                    WHERE recordingSessionId = recording_sessions.id AND state != ?
                  )
            )
            """, arguments: [TranscriptionMode.batch.rawValue, RecordingAudioSegmentState.purged.rawValue]) ?? false
        }
    }

    func listWorkspaces() throws -> [WorkspaceRecord] {
        try dbQueue.read {
            try WorkspaceRecord.order(Column("name")).fetchAll($0)
        }
    }

    func createGeneration(
        workspaceIds: Set<UUID>, reason: BackupMetadata.Reason = .manual, transferCopy: Bool = false
    ) throws -> BackupGeneration {
        try Self.createGeneration(
            workspaceIds: workspaceIds,
            dbQueue: dbQueue,
            directoryURL: transferCopy ? transferDirectoryURL : backupDirectoryURL,
            reason: reason,
            appVersion: appVersion,
            appBuild: appBuild,
            fileStoreDirectory: backupDirectoryURL.deletingLastPathComponent().appending(path: "FileStore")
        )
    }

    nonisolated static func createGeneration(
        workspaceIds: Set<UUID>,
        dbQueue: any DatabaseWriter,
        directoryURL: URL,
        reason: BackupMetadata.Reason,
        appVersion: String,
        appBuild: String,
        fileStoreDirectory: URL? = nil
    ) throws -> BackupGeneration {
        guard !workspaceIds.isEmpty else { throw BackupServiceError.invalidBackup }
        let manager = FileManager.default
        try ensureDirectory(directoryURL, fileManager: manager)
        let generationID = UUID.v7()
        let temporaryURL = directoryURL.appending(path: ".\(generationID).tmp.sqlite")
        defer { try? manager.removeItem(at: temporaryURL) }
        // A WAL reader keeps one consistent snapshot without blocking the live writer, so skip the full-database copy.
        // The WAL path never touches `dbQueue`, whose serial queue would wait behind the app's own writes.
        var snapshotURL: URL?
        if !usesWAL(path: dbQueue.path) {
            let url = directoryURL.appending(path: ".\(generationID).source.sqlite")
            snapshotURL = url
            let snapshot = try DatabaseQueue(path: url.path, configuration: AppDatabaseManager.configuration())
            defer { try? snapshot.close() }
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            try dbQueue.backup(to: snapshot)
            try snapshot.close()
        }
        defer { if let snapshotURL { try? manager.removeItem(at: snapshotURL) } }
        let sourcePath = snapshotURL?.path ?? dbQueue.path
        let destination = try AppDatabaseManager.migratedFile(path: temporaryURL.path)
        defer { try? destination.close() }
        try destination.dbQueue.writeWithoutTransaction { db in
            try db.execute(sql: "ATTACH DATABASE ? AS backup_source", arguments: [sourcePath])
        }
        let archiveDirectory = directoryURL.appending(path: ".\(generationID).archive")
        try manager.createDirectory(at: archiveDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: archiveDirectory) }
        let storeDirectory = fileStoreDirectory ?? URL(filePath: dbQueue.path).deletingLastPathComponent().appending(path: "FileStore")
        let originals = try? ScreenshotFileStore(directory: storeDirectory, readOnly: true)
        var paths = ["database.sqlite"]
        // DEFERRED, not GRDB's default IMMEDIATE: IMMEDIATE would also write-lock the attached source, the live database on the WAL path.
        // The file rows share this transaction, so they come from the same source snapshot as the copied rows.
        var metadata: BackupMetadata?
        try destination.dbQueue.writeWithoutTransaction { db in
            try db.inTransaction(.deferred) {
                var workspaces: [BackupWorkspace] = []
                for workspaceId in workspaceIds.sorted(by: { $0.uuidString < $1.uuidString }) {
                    guard let workspace = try WorkspaceRecord.fetchOne(
                        db,
                        sql: "SELECT * FROM backup_source.workspaces WHERE id = ?",
                        arguments: [workspaceId]
                    ) else {
                        throw BackupServiceError.invalidBackup
                    }
                    let unresolved = try Self.unresolvedAudioCount(in: db, workspaceId: workspaceId, schema: "backup_source.")
                    guard unresolved == 0 else { throw BackupServiceError.unresolvedAudio(unresolved) }
                    try WorkspaceBackupTransfer.copy(
                        workspaceId: workspaceId, in: db,
                        destinationWorkspace: WorkspaceBackupTransfer.portableWorkspace(workspace), remapIDs: false
                    )
                    workspaces.append(BackupWorkspace(id: workspace.id, name: workspace.name))
                }
                let generated = BackupMetadata(
                    formatVersion: BackupMetadata.currentFormatVersion, generationId: generationID, createdAt: .now,
                    schemaVersion: AppDatabaseManager.currentSchemaVersion,
                    migrationIdentifier: AppDatabaseManager.currentMigrationIdentifier,
                    appVersion: appVersion, appBuild: appBuild, reason: reason, workspaces: workspaces
                )
                try clearSearchIndex(in: db)
                try writeMetadata(generated, in: db)
                try WorkspaceBackupTransfer.validateIntegrity(in: db)
                for workspaceId in workspaceIds {
                    let rows = try Row.fetchCursor(db, sql: """
                    SELECT f.*, b.imageData AS legacyBytes FROM backup_source.files f
                    LEFT JOIN backup_source.file_migration_content b ON b.fileId = f.id WHERE f.workspace_id = ? ORDER BY f.id
                    """, arguments: [workspaceId])
                    while let row = try rows.next() {
                        let file = try FileRecord(row: row)
                        let bytes: Data
                        if let legacy: Data = row["legacyBytes"] {
                            bytes = legacy
                        } else {
                            guard let reference = file.localReference,
                                  let content = try originals?.read(
                                      JSONDecoder().decode(ScreenshotRemoteReference.self, from: Data(reference.utf8)),
                                      variant: .original
                                  ) else {
                                throw ScreenshotContentError.unavailable
                            }
                            bytes = content.data
                        }
                        guard Int64(bytes.count) == file.size,
                              ScreenshotRemoteReference.digest(bytes) == file.contentHash else { throw ScreenshotContentError.integrityFailure }
                        let path = "files/\(file.id.uuidString.lowercased())/original"
                        let output = archiveDirectory.appending(path: path)
                        try manager.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try bytes.write(to: output, options: .atomic)
                        paths.append(path)
                    }
                }
                metadata = generated
                return .commit
            }
        }
        guard let metadata else { throw BackupServiceError.invalidBackup }
        try destination.close()
        let databaseURL = archiveDirectory.appending(path: "database.sqlite")
        try manager.moveItem(at: temporaryURL, to: databaseURL)
        let temporaryArchive = directoryURL.appending(path: ".\(generationID).tmp.\(BackupArchive.filenameExtension)")
        defer { try? manager.removeItem(at: temporaryArchive) }
        let validatedMetadata = try readAndValidateMetadata(at: databaseURL, scratchDirectory: directoryURL)
        let manifest = try BackupArchive.create(directory: archiveDirectory, metadata: validatedMetadata, paths: paths, at: temporaryArchive)
        try validateArchiveFiles(databaseURL: databaseURL, manifest: manifest)
        // The database above was already validated; re-read only the written bytes instead of extracting the archive.
        try BackupArchive.verify(at: temporaryArchive, matches: manifest)
        let url = directoryURL.appending(path: "Dahlia-\(metadata.generationId).\(BackupArchive.filenameExtension)")
        try manager.moveItem(at: temporaryArchive, to: url)
        return BackupGeneration(fileURL: url, metadata: validatedMetadata, fileSize: fileSize(at: url), validationError: nil)
    }

    /// Header bytes 18–19 are 2 in WAL mode; anything unreadable takes the snapshot-copy path.
    private nonisolated static func usesWAL(path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 20), header.count == 20 else { return false }
        return header[18] == 2 && header[19] == 2
    }

    private nonisolated static func clearSearchIndex(in db: Database) throws {
        try db.execute(sql: "DELETE FROM search_documents_fts; DELETE FROM search_documents; DELETE FROM jobs_background")
        try db.execute(sql: "UPDATE search_index_state SET phase = 'pending', totalCount = 0, completedCount = 0")
    }

    func importGeneration(from sourceURL: URL, transferCopy: Bool = false) throws -> BackupGeneration {
        let directory = transferCopy ? transferDirectoryURL : backupDirectoryURL
        try ensureDirectory(directory)
        let temporaryURL = directory.appending(path: ".import-\(UUID.v7().uuidString).tmp.sqlite")
        defer { try? fileManager.removeItem(at: temporaryURL) }
        try fileManager.copyItem(at: sourceURL, to: temporaryURL)
        let metadata = try Self.readAndValidateMetadata(at: temporaryURL, scratchDirectory: transferDirectoryURL)
        guard try BackupArchive.isArchive(temporaryURL) else { throw BackupServiceError.invalidBackup }
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporaryURL.path)
        let importedURL = directory.appending(
            path: "Imported-\(filename(for: metadata, uniqueSuffix: UUID.v7().uuidString))"
        )
        try fileManager.moveItem(at: temporaryURL, to: importedURL)
        return BackupGeneration(
            fileURL: importedURL,
            metadata: metadata,
            fileSize: Self.fileSize(at: importedURL),
            validationError: nil
        )
    }

    func exportGeneration(_ generation: BackupGeneration, to destinationURL: URL) throws {
        try validateManagedGenerationFile(generation.fileURL)
        let temporaryURL = destinationURL.deletingLastPathComponent()
            .appending(path: ".dahlia-export-\(UUID.v7().uuidString).sqlite")
        defer { try? fileManager.removeItem(at: temporaryURL) }
        try fileManager.copyItem(at: generation.fileURL, to: temporaryURL)
        if fileManager.fileExists(atPath: destinationURL.path) {
            _ = try fileManager.replaceItemAt(destinationURL, withItemAt: temporaryURL)
        } else {
            try fileManager.moveItem(at: temporaryURL, to: destinationURL)
        }
    }

    func deleteGeneration(_ generation: BackupGeneration) throws {
        try validateManagedGenerationFile(generation.fileURL)
        try fileManager.removeItem(at: generation.fileURL)
    }

    func discardTransferCopy(_ generation: BackupGeneration) throws {
        try validateManagedGenerationFile(generation.fileURL, in: transferDirectoryURL)
        try fileManager.removeItem(at: generation.fileURL)
    }

    /// Only called during launch, after the process mutation lock and before any transfer can start.
    nonisolated static func removeAbandonedTransfers(applicationSupportURL: URL) throws {
        let directory = applicationSupportURL.appending(path: transferDirectoryName, directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func prepareRestore(
        from generation: BackupGeneration, requests: [WorkspaceBackupRestoreRequest]
    ) async throws -> PendingDatabaseRestore {
        guard let listedMetadata = generation.metadata, generation.isValid else { throw BackupServiceError.invalidBackup }
        let directory = generation.fileURL.deletingLastPathComponent().standardizedFileURL
        guard [backupDirectoryURL.standardizedFileURL, transferDirectoryURL.standardizedFileURL].contains(directory) else {
            throw BackupServiceError.generationNotFound
        }
        try validateManagedGenerationFile(generation.fileURL, in: directory)
        let metadata = try Self.readAndValidateMetadata(at: generation.fileURL, scratchDirectory: transferDirectoryURL)
        guard metadata == listedMetadata else { throw BackupServiceError.invalidBackup }
        _ = try await dbQueue.read { try Self.validateRestoreRequests(requests, metadata: metadata, in: $0) }
        guard try !preflightItems().contains(where: \.isWorkInProgress), try !hasProcessingAudio() else {
            throw BackupServiceError.unresolvedAudio(1)
        }
        try ensureDirectory(restoreDirectoryURL)
        let markerURL = restoreDirectoryURL.appending(path: Self.pendingRestoreFilename)
        guard !fileManager.fileExists(atPath: markerURL.path) else { throw BackupServiceError.restoreAlreadyPending }
        let stagedFilename = "staged-\(UUID.v7()).\(generation.fileURL.pathExtension)"
        let stagedURL = restoreDirectoryURL.appending(path: stagedFilename)
        do {
            try fileManager.copyItem(at: generation.fileURL, to: stagedURL)
            guard try Self.readAndValidateMetadata(at: stagedURL, scratchDirectory: transferDirectoryURL) == metadata
            else { throw BackupServiceError.invalidBackup }
            let marker = try PendingDatabaseRestore(
                stagedFilename: stagedFilename, sha256: Self.sha256(of: stagedURL), requestedAt: .now,
                sourceMetadata: metadata, requests: requests
            )
            try JSONEncoder.backupEncoder.encode(marker).write(to: markerURL, options: [.atomic])
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: markerURL.path)
            return marker
        } catch {
            try? fileManager.removeItem(at: stagedURL)
            throw error
        }
    }

    nonisolated static func validateRestoreRequests(
        _ requests: [WorkspaceBackupRestoreRequest], metadata: BackupMetadata, in db: Database
    ) throws -> [UUID: WorkspaceRecord] {
        let sources = Set(metadata.workspaces.map(\.id))
        guard !requests.isEmpty,
              Set(requests.map(\.sourceWorkspaceId)).count == requests.count,
              Set(requests.map(\.targetWorkspaceId)).count == requests.count else { throw BackupServiceError.invalidBackup }
        var targets: [UUID: WorkspaceRecord] = [:]
        for request in requests {
            guard sources.contains(request.sourceWorkspaceId), request.name.nilIfBlank != nil else { throw BackupServiceError.invalidBackup }
            switch request.mode {
            case .overwrite:
                guard request.targetWorkspaceId == request.sourceWorkspaceId else { throw BackupServiceError.invalidBackup }
                let target = try WorkspaceBackupTransfer.validateLocalTarget(id: request.targetWorkspaceId, in: db)
                let unresolved = try unresolvedAudioCount(in: db, workspaceId: target.id)
                guard unresolved == 0 else { throw BackupServiceError.unresolvedAudio(unresolved) }
                targets[target.id] = target
            case .newWorkspace:
                guard !sources.contains(request.targetWorkspaceId), try WorkspaceRecord.fetchOne(db, key: request.targetWorkspaceId) == nil else {
                    throw BackupServiceError.restoreTargetUnavailable
                }
            }
        }
        return targets
    }

    nonisolated static func pendingRestoreURL(
        applicationSupportURL: URL = DahliaApplicationSupport.currentDirectoryURL
    ) -> URL {
        applicationSupportURL
            .appending(path: restoreDirectoryName, directoryHint: .isDirectory)
            .appending(path: pendingRestoreFilename)
    }

    nonisolated static func readAndValidateMetadata(at url: URL, scratchDirectory: URL) throws -> BackupMetadata {
        try readMetadata(at: url, validateIntegrity: true, scratchDirectory: scratchDirectory)
    }

    private nonisolated static func validateArchiveFiles(databaseURL: URL, manifest: BackupArchiveManifest) throws {
        var config = Configuration()
        config.readonly = true
        let database = try DatabaseQueue(path: databaseURL.path, configuration: config)
        defer { try? database.close() }
        try database.read { db in
            let files = try FileRecord.fetchAll(db)
            guard manifest.entries.count == files.count + 1,
                  try Int.fetchOne(db, sql: "SELECT count(*) FROM file_migration_content") == 0
            else { throw BackupServiceError.invalidBackup }
            let entries = Dictionary(uniqueKeysWithValues: manifest.entries.map { ($0.path, $0) })
            for file in files {
                guard let entry = entries["files/\(file.id.uuidString.lowercased())/original"],
                      entry.size == file.size, entry.checksum == file.checksum, file.uri == nil,
                      file.localReference == nil, file.remoteReference == nil else { throw BackupServiceError.invalidBackup }
            }
        }
    }

    private nonisolated static func readMetadata(
        at url: URL,
        validateIntegrity shouldValidateIntegrity: Bool,
        scratchDirectory: URL
    ) throws -> BackupMetadata {
        if try BackupArchive.isArchive(url) {
            guard shouldValidateIntegrity else { return try BackupArchive.readManifest(at: url).metadata }
            return try BackupArchive.withExtracted(at: url, scratchDirectory: scratchDirectory) { directory, manifest in
                let databaseURL = directory.appending(path: "database.sqlite")
                let metadata = try readMetadata(at: databaseURL, validateIntegrity: true, scratchDirectory: scratchDirectory)
                guard metadata == manifest.metadata else { throw BackupServiceError.invalidBackup }
                try validateArchiveFiles(databaseURL: databaseURL, manifest: manifest)
                return metadata
            }
        }
        var configuration = Configuration()
        configuration.readonly = true
        let queue = try DatabaseQueue(path: url.path, configuration: configuration)
        defer { try? queue.close() }
        return try queue.read { db in
            if shouldValidateIntegrity {
                try WorkspaceBackupTransfer.validateIntegrity(in: db)
            }
            guard try db.tableExists(metadataTableName),
                  try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(metadataTableName)") == 1,
                  let row = try Row.fetchOne(db, sql: "SELECT * FROM \(metadataTableName) LIMIT 1") else {
                throw BackupServiceError.invalidBackup
            }
            let format: Int = try row.decode(forColumn: "formatVersion")
            guard format == BackupMetadata.currentFormatVersion else { throw BackupServiceError.incompatibleFormat(format) }
            guard let generationID = try UUID(uuidString: row.decode(String.self, forColumn: "generationId")),
                  let reason = try BackupMetadata.Reason(rawValue: row.decode(String.self, forColumn: "reason")) else {
                throw BackupServiceError.invalidBackup
            }
            let json: String = try row.decode(forColumn: "workspacesJSON")
            let workspaces = try JSONDecoder().decode([BackupWorkspace].self, from: Data(json.utf8))
            guard !workspaces.isEmpty, Set(workspaces.map(\.id)).count == workspaces.count else { throw BackupServiceError.invalidBackup }
            let metadata = try BackupMetadata(
                formatVersion: format,
                generationId: generationID,
                createdAt: row.decode(forColumn: "createdAt"),
                schemaVersion: row.decode(forColumn: "schemaVersion"),
                migrationIdentifier: row.decode(forColumn: "migrationIdentifier"),
                appVersion: row.decode(forColumn: "appVersion"),
                appBuild: row.decode(forColumn: "appBuild"),
                reason: reason, workspaces: workspaces
            )
            if shouldValidateIntegrity {
                let schemaMigrator = AppDatabaseManager.schemaMigrator(for: metadata.migrationIdentifier)
                guard let index = schemaMigrator.migrations.firstIndex(of: metadata.migrationIdentifier),
                      metadata.schemaVersion == AppDatabaseManager.schemaVersion(from: metadata.migrationIdentifier) else {
                    throw BackupServiceError.newerSchema(metadata.migrationIdentifier)
                }
                guard try schemaMigrator.completedMigrations(db) == Array(schemaMigrator.migrations.prefix(index + 1)),
                      try !schemaMigrator.hasBeenSuperseded(db),
                      try AppDatabaseManager.hasExpectedSchema(db, upTo: metadata.migrationIdentifier, excludingTableNames: [metadataTableName]),
                      try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM workspaces") == workspaces.count
                else { throw BackupServiceError.invalidBackup }
                for workspace in workspaces {
                    guard try String.fetchOne(db, sql: "SELECT name FROM workspaces WHERE id = ?", arguments: [workspace.id]) == workspace
                        .name else {
                        throw BackupServiceError.invalidBackup
                    }
                }
            }
            return metadata
        }
    }

    nonisolated static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
            digest.update(data: data)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func filename(for metadata: BackupMetadata, uniqueSuffix: String? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = uniqueSuffix ?? metadata.generationId.uuidString
        return "Dahlia-Backup-\(formatter.string(from: metadata.createdAt))-schema-v\(metadata.schemaVersion)-\(suffix).\(BackupArchive.filenameExtension)"
    }

    private func ensureDirectory(_ url: URL) throws {
        try Self.ensureDirectory(url, fileManager: fileManager)
    }

    nonisolated static func ensureDirectory(_ url: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw BackupServiceError.invalidBackup
        }
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private func validateManagedGenerationFile(_ url: URL) throws {
        try validateManagedGenerationFile(url, in: backupDirectoryURL)
    }

    private func validateManagedGenerationFile(_ url: URL, in directory: URL) throws {
        let standardizedDirectory = directory.standardizedFileURL
        guard url.deletingLastPathComponent().standardizedFileURL == standardizedDirectory else {
            throw BackupServiceError.generationNotFound
        }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true,
              values.isSymbolicLink != true,
              url.resolvingSymlinksInPath().deletingLastPathComponent()
              == standardizedDirectory.resolvingSymlinksInPath() else {
            throw BackupServiceError.generationNotFound
        }
    }

    private nonisolated static func writeMetadata(_ metadata: BackupMetadata, in db: Database) throws {
        try db.execute(sql: "DROP TABLE IF EXISTS \(metadataTableName)")
        try db.create(table: metadataTableName) { table in
            table.column("formatVersion", .integer).notNull()
            table.column("generationId", .text).notNull()
            table.column("createdAt", .datetime).notNull()
            table.column("schemaVersion", .integer).notNull()
            table.column("migrationIdentifier", .text).notNull()
            table.column("appVersion", .text).notNull()
            table.column("appBuild", .text).notNull()
            table.column("reason", .text).notNull()
            table.column("workspacesJSON", .text).notNull()
        }
        try db.execute(
            sql: """
            INSERT INTO \(metadataTableName)
                (formatVersion, generationId, createdAt, schemaVersion, migrationIdentifier, appVersion, appBuild, reason, workspacesJSON)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            arguments: [
                metadata.formatVersion,
                metadata.generationId.uuidString,
                metadata.createdAt,
                metadata.schemaVersion,
                metadata.migrationIdentifier,
                metadata.appVersion,
                metadata.appBuild,
                metadata.reason.rawValue,
                String(decoding: JSONEncoder().encode(metadata.workspaces), as: UTF8.self),
            ]
        )
    }

    nonisolated static func unresolvedAudioCount(in db: Database, workspaceId: UUID, schema: String = "") throws -> Int {
        try Int.fetchOne(
            db,
            sql: """
            SELECT COUNT(*)
            FROM \(schema)recording_sessions
            WHERE meetingId IN (SELECT id FROM \(schema)meetings WHERE workspace_id = ?)
              AND transcriptionMode = ?
              AND batchCompletedAt IS NULL
              AND batchDiscardedAt IS NULL
              AND EXISTS (
                  SELECT 1 FROM \(schema)recording_audio_segments
                  WHERE recording_audio_segments.recordingSessionId = recording_sessions.id
                    AND recording_audio_segments.state != ?
              )
            """,
            arguments: [workspaceId, TranscriptionMode.batch.rawValue, RecordingAudioSegmentState.purged.rawValue]
        ) ?? 0
    }

    private nonisolated static func fileSize(at url: URL) -> Int64 {
        let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return Int64(size ?? 0)
    }
}

private extension JSONEncoder {
    static var backupEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .deferredToDate
        return encoder
    }
}

extension JSONDecoder {
    static var backupDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate
        return decoder
    }
}
