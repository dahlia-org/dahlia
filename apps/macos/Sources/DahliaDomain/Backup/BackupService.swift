import CryptoKit
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package enum BackupServiceError: LocalizedError, Equatable {
    case unresolvedAudio(Int)
    case invalidBackup
    case incompatibleFormat(Int)
    case newerSchema(String)
    case integrityCheckFailed(String)
    case restoreAlreadyPending
    case restoreTargetUnavailable
    case generationNotFound

    package var errorDescription: String? {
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

package struct PendingDatabaseRestore: Codable, Equatable, Sendable {
    package let stagedFilename: String
    package let sha256: String
    package let requestedAt: Date
    package let sourceMetadata: BackupMetadata
    package let requests: [WorkspaceBackupRestoreRequest]

    package init(
        stagedFilename: String,
        sha256: String,
        requestedAt: Date,
        sourceMetadata: BackupMetadata,
        requests: [WorkspaceBackupRestoreRequest]
    ) {
        self.stagedFilename = stagedFilename
        self.sha256 = sha256
        self.requestedAt = requestedAt
        self.sourceMetadata = sourceMetadata
        self.requests = requests
    }
}

// Backup operations intentionally share one serialized filesystem/database owner.

package actor BackupService {
    package static let metadataTableName = "dahlia_backup_metadata"
    package static let backupDirectoryName = "Backups"
    package static let transferDirectoryName = "BackupTransfers"
    package static let restoreDirectoryName = "Restore"
    package static let pendingRestoreFilename = "pending-restore.json"

    let dbQueue: any DatabaseWriter
    let backupDirectoryURL: URL
    let transferDirectoryURL: URL
    let restoreDirectoryURL: URL
    let fileManager: FileManager
    let appVersion: String
    let appBuild: String

    package init(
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

    package func listGenerations() throws -> [BackupGeneration] {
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

    package func preflightItems(workspaceId: UUID? = nil) throws -> [BackupPreflightItem] {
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

    package func hasProcessingAudio() throws -> Bool {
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

    package func listWorkspaces() throws -> [WorkspaceRecord] {
        try dbQueue.read {
            try WorkspaceRecord.order(Column("name")).fetchAll($0)
        }
    }

    package func importGeneration(from sourceURL: URL, transferCopy: Bool = false) throws -> BackupGeneration {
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

    package func exportGeneration(_ generation: BackupGeneration, to destinationURL: URL) throws {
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

    package func deleteGeneration(_ generation: BackupGeneration) throws {
        try validateManagedGenerationFile(generation.fileURL)
        try fileManager.removeItem(at: generation.fileURL)
    }

    package func discardTransferCopy(_ generation: BackupGeneration) throws {
        try validateManagedGenerationFile(generation.fileURL, in: transferDirectoryURL)
        try fileManager.removeItem(at: generation.fileURL)
    }

    /// Only called during launch, after the process mutation lock and before any transfer can start.
    package nonisolated static func removeAbandonedTransfers(applicationSupportURL: URL) throws {
        let directory = applicationSupportURL.appending(path: transferDirectoryName, directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    package nonisolated static func sha256(of url: URL) throws -> String {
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

    func ensureDirectory(_ url: URL) throws {
        try Self.ensureDirectory(url, fileManager: fileManager)
    }

    package nonisolated static func ensureDirectory(_ url: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw BackupServiceError.invalidBackup
        }
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    func validateManagedGenerationFile(_ url: URL) throws {
        try validateManagedGenerationFile(url, in: backupDirectoryURL)
    }

    func validateManagedGenerationFile(_ url: URL, in directory: URL) throws {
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

    nonisolated static func writeMetadata(_ metadata: BackupMetadata, in db: Database) throws {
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

    package nonisolated static func unresolvedAudioCount(in db: Database, workspaceId: UUID, schema: String = "") throws -> Int {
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

    nonisolated static func fileSize(at url: URL) -> Int64 {
        let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        return Int64(size ?? 0)
    }
}

extension JSONEncoder {
    static var backupEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .deferredToDate
        return encoder
    }
}

package extension JSONDecoder {
    static var backupDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .deferredToDate
        return decoder
    }
}
