import CryptoKit
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension BackupService {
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

    internal nonisolated static func validateArchiveFiles(databaseURL: URL, manifest: BackupArchiveManifest) throws {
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

    internal nonisolated static func readMetadata(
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
                try validateBackupSchema(metadata, workspaces: workspaces, in: db)
            }
            return metadata
        }
    }

    private nonisolated static func validateBackupSchema(_ metadata: BackupMetadata, workspaces: [BackupWorkspace], in db: Database) throws {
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

}
