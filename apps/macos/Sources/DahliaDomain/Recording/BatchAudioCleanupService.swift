import DahliaFoundation
import DahliaStorage
import Darwin
import Foundation
import GRDB

/// Plans postcommit audio cleanup without changing files referenced by surviving rows.
package enum BatchAudioCleanupService {
    package struct DeletionTarget: Sendable {
        package let baseURL: URL
        package let relativePath: String

        package init(baseURL: URL, relativePath: String) {
            self.baseURL = baseURL
            self.relativePath = relativePath
        }
    }

    struct FileIdentity: Codable, Equatable, Sendable {
        let inode: UInt64
        let isDirectory: Bool
        let birthSeconds: Int64
        let birthNanoseconds: Int64

        static func read(at url: URL) throws -> Self? {
            var info = stat()
            guard lstat(url.path, &info) == 0 else {
                if errno == ENOENT { return nil }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return Self(
                inode: UInt64(info.st_ino),
                isDirectory: info.st_mode & S_IFMT == S_IFDIR,
                birthSeconds: Int64(info.st_birthtimespec.tv_sec),
                birthNanoseconds: Int64(info.st_birthtimespec.tv_nsec)
            )
        }
    }

    struct DeletionFile: Codable, Sendable {
        struct Ancestor: Codable, Sendable {
            let url: URL
            let identity: FileIdentity
        }

        let url: URL
        let identity: FileIdentity
        let ancestors: [Ancestor]

        func hasRecordedAncestors() throws -> Bool {
            for ancestor in ancestors {
                guard let current = try FileIdentity.read(at: ancestor.url) else { return false }
                guard current == ancestor.identity else { throw RecordingAudioStoreError.invalidPath }
            }
            return true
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

    static func planFiles(_ targets: [DeletionTarget]) throws -> [DeletionFile] {
        var files: [DeletionFile] = []
        var seenPaths: Set<String> = []
        func append(_ url: URL, ancestors: [DeletionFile.Ancestor]) throws {
            guard seenPaths.insert(url.standardizedFileURL.path).inserted,
                  let identity = try FileIdentity.read(at: url) else { return }
            if identity.isDirectory {
                let childAncestors = ancestors + [.init(url: url, identity: identity)]
                for name in try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() {
                    try append(url.appending(path: name), ancestors: childAncestors)
                }
            }
            files.append(DeletionFile(url: url, identity: identity, ancestors: ancestors))
        }
        for target in targets {
            guard let finalURL = BatchAudioStorage.safeURL(baseURL: target.baseURL, relativePath: target.relativePath) else {
                throw RecordingAudioStoreError.invalidPath
            }
            let partialURL = finalURL.deletingPathExtension().appendingPathExtension("partial.caf")
            let ancestors = try recordedAncestors(of: finalURL)
            try append(finalURL, ancestors: ancestors)
            try append(partialURL, ancestors: ancestors)
        }
        return files
    }

    private static func recordedAncestors(of file: URL) throws -> [DeletionFile.Ancestor] {
        var ancestors: [DeletionFile.Ancestor] = []
        var current = file.deletingLastPathComponent()
        while true {
            if let identity = try FileIdentity.read(at: current) {
                ancestors.append(.init(url: current, identity: identity))
            }
            if current.path == "/" { break }
            current = current.deletingLastPathComponent()
        }
        return ancestors.reversed()
    }

    static func unlinkFile(_ url: URL) throws {
        guard unlink(url.path) == 0 || errno == ENOENT else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    static func discardFiles(
        _ files: [DeletionFile],
        removeItem: (URL) throws -> Void = Self.unlinkFile
    ) throws {
        var firstError: (any Error)?
        for file in files {
            do {
                guard try file.hasRecordedAncestors(),
                      let identity = try FileIdentity.read(at: file.url) else { continue }
                guard identity == file.identity else { throw RecordingAudioStoreError.invalidPath }
                if identity.isDirectory {
                    // Never remove descendants that appeared or changed after the intent was recorded.
                    guard rmdir(file.url.path) == 0 || errno == ENOTEMPTY || errno == ENOENT else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                } else {
                    try removeItem(file.url)
                }
            } catch CocoaError.fileNoSuchFile {
                continue
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError { throw firstError }
    }
}
