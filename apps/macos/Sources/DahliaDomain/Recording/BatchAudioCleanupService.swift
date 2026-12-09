import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Stages audio files while a parent deletion commits, restoring them if the database rejects it.
package enum BatchAudioCleanupService {
    package struct DeletionTarget: Sendable {
        package let baseURL: URL
        package let relativePath: String

        package init(baseURL: URL, relativePath: String) {
            self.baseURL = baseURL
            self.relativePath = relativePath
        }
    }

    package struct StagedFile: Codable, Sendable {
        package let originalURL: URL
        package let stagedURL: URL

        package init(originalURL: URL, stagedURL: URL) {
            self.originalURL = originalURL
            self.stagedURL = stagedURL
        }
    }

    package static func deletionTargets(
        meetingIds: Set<UUID>,
        dbQueue: any WriteDatabase,
        includeWorkspaceAudio: Bool = true
    ) throws -> [DeletionTarget] {
        guard !meetingIds.isEmpty else { return [] }
        return try dbQueue.read { db in
            var arguments = StatementArguments(meetingIds)
            let storageCondition: String
            if includeWorkspaceAudio {
                storageCondition = ""
            } else {
                storageCondition = "AND recording_audio_files.storageLocation = ?"
                arguments += [RecordingAudioStorageLocation.managed.rawValue]
            }
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT coalesce(recording_audio_files.original_workspace_path, workspaces.path) AS workspacePath,
                       recording_audio_files.storageLocation AS storageLocation,
                       recording_audio_files.relativePath AS relativePath
                FROM recording_audio_files
                JOIN recording_sessions ON recording_sessions.id = recording_audio_files.recordingSessionId
                JOIN meetings ON meetings.id = recording_sessions.meetingId
                JOIN workspaces ON workspaces.id = meetings.workspace_id
                WHERE meetings.id IN (\(meetingIds.map { _ in "?" }.joined(separator: ",")))
                \(storageCondition)
                """,
                arguments: arguments
            )
            let legacy: [DeletionTarget] = rows.compactMap { row in
                guard let location = RecordingAudioStorageLocation(rawValue: row["storageLocation"]) else { return nil }
                let baseURL: URL
                switch location {
                case .managed:
                    baseURL = BatchAudioStorage.managedRootURL
                case .workspace:
                    guard let workspacePath: String = row["workspacePath"] else { return nil }
                    baseURL = URL(fileURLWithPath: workspacePath)
                }
                return DeletionTarget(
                    baseURL: baseURL,
                    relativePath: row["relativePath"]
                )
            }
            let archives = try RecordingArchiveRecord.filter(meetingIds.contains(Column("meetingId"))).fetchAll(db)
            let compressed = archives.map { archive in
                DeletionTarget(baseURL: BatchAudioStorage.managedRootURL, relativePath: "archives/\(archive.sessionId.uuidString.lowercased())")
            }
            return legacy + compressed
        }
    }

    package static func planFiles(_ targets: [DeletionTarget]) throws -> [StagedFile] {
        var files: [StagedFile] = []
        var seenPaths: Set<String> = []
        for target in targets {
            guard let finalURL = BatchAudioStorage.safeURL(baseURL: target.baseURL, relativePath: target.relativePath) else {
                throw RecordingAudioStoreError.invalidPath
            }
            let partialURL = finalURL.deletingPathExtension().appendingPathExtension("partial.caf")
            for originalURL in [finalURL, partialURL]
                where seenPaths.insert(originalURL.standardizedFileURL.path).inserted
                && FileManager.default.fileExists(atPath: originalURL.path) {
                let stagedURL = originalURL.deletingLastPathComponent()
                    .appending(path: ".dahlia-delete-\(UUID().uuidString)-\(originalURL.lastPathComponent)")
                files.append(StagedFile(originalURL: originalURL, stagedURL: stagedURL))
            }
        }
        return files
    }

    static func stagePlannedFiles(_ files: [StagedFile]) throws {
        var stagedFiles: [StagedFile] = []
        do {
            for file in files {
                try FileManager.default.moveItem(at: file.originalURL, to: file.stagedURL)
                stagedFiles.append(file)
            }
        } catch let operationError {
            do {
                try restoreStagedFiles(stagedFiles)
            } catch let rollbackError {
                throw ProjectWorkspaceError.rollbackFailed(
                    operation: operationError.localizedDescription,
                    rollback: rollbackError.localizedDescription
                )
            }
            throw operationError
        }
    }

    package static func restoreStagedFiles(_ stagedFiles: [StagedFile]) throws {
        try restoreStagedFiles(
            stagedFiles,
            fileExists: {
                do {
                    _ = try FileManager.default.attributesOfItem(atPath: $0.path)
                    return true
                } catch CocoaError.fileReadNoSuchFile {
                    return false
                } catch CocoaError.fileNoSuchFile {
                    return false
                }
            },
            moveItem: { try FileManager.default.moveItem(at: $0, to: $1) }
        )
    }

    package static func restoreStagedFiles(
        _ stagedFiles: [StagedFile],
        fileExists: (URL) throws -> Bool,
        moveItem: (URL, URL) throws -> Void
    ) throws {
        var firstError: (any Error)?
        for stagedFile in stagedFiles.reversed() {
            do {
                guard try fileExists(stagedFile.stagedURL) else { continue }
                try moveItem(stagedFile.stagedURL, stagedFile.originalURL)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError {
            throw firstError
        }
    }

    package static func discardStagedFiles(
        _ stagedFiles: [StagedFile],
        removeItem: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) throws {
        var firstError: (any Error)?
        for stagedFile in stagedFiles {
            do {
                try removeItem(stagedFile.stagedURL)
            } catch CocoaError.fileNoSuchFile {
                continue
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError {
            throw firstError
        }
    }
}
