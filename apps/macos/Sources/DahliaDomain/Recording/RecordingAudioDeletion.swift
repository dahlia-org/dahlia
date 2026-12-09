import DahliaFoundation
import DahliaStorage
import Darwin
import Foundation
import GRDB

/// Holds the same session leases as capture and batch readers until parent deletion commits or rolls back.
struct RecordingAudioDeletion: Sendable {
    let files: [BatchAudioCleanupService.StagedFile]
    private let lease: RecordingAudioFileLease.Lease
    private let sessionDirectories: [URL]
    private let journal: RecordingAudioDeletionJournal

    init(meetingIds: Set<UUID>, database: any WriteDatabase, managedRootURL: URL, includeWorkspaceAudio: Bool = true) throws {
        let sessions = try database.read { db in
            try Row.fetchAll(db, sql: """
            SELECT DISTINCT recording_sessions.id, recording_sessions.meetingId
            FROM recording_sessions JOIN recording_audio_segments
              ON recording_audio_segments.recordingSessionId = recording_sessions.id
            WHERE recording_sessions.meetingId IN (\(meetingIds.map { _ in "?" }.joined(separator: ",")))
            """, arguments: StatementArguments(meetingIds)).map { row in
                RecordingAudioFileLease.Session(meetingId: row["meetingId"], sessionId: row["id"])
            }
        }
        lease = try RecordingAudioFileLease.acquireParentDeletionLease(sessions: sessions, managedRootURL: managedRootURL)
        sessionDirectories = sessions.map {
            RecordingAudioFileLease.sessionDirectoryURL(meetingId: $0.meetingId, sessionId: $0.sessionId, managedRootURL: managedRootURL)
        }
        let segments = try database.read { db in
            try RecordingAudioSegmentRecord
                .filter(sessions.map(\.sessionId).contains(Column("recordingSessionId")))
                .fetchAll(db)
        }
        guard !segments.contains(where: { [.recording, .finalizing, .purgePending].contains($0.state) }) else {
            throw RecordingAudioStoreError.invalidState
        }
        for segment in segments where segment.state != .purged {
            for path in [segment.finalRelativePath, segment.partialRelativePath] {
                let components = path.split(separator: "/", omittingEmptySubsequences: false)
                let file = managedRootURL.appending(path: path)
                guard !components.isEmpty, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
                      try !RecordingAudioFileLease.parentPathContainsSymbolicLink(file, stoppingAt: managedRootURL),
                      (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) == nil else {
                    throw RecordingAudioStoreError.invalidPath
                }
            }
            let partialPath = (segment.finalRelativePath as NSString).deletingPathExtension + ".partial.caf"
            guard segment.partialRelativePath == partialPath else { throw RecordingAudioStoreError.invalidPath }
        }
        let targets = try BatchAudioCleanupService.deletionTargets(
            meetingIds: meetingIds, dbQueue: database, includeWorkspaceAudio: includeWorkspaceAudio
        ) + segments.filter { $0.state != .purged }.map {
            BatchAudioCleanupService.DeletionTarget(baseURL: managedRootURL, relativePath: $0.finalRelativePath)
        }
        files = try BatchAudioCleanupService.planFiles(targets)
        journal = try RecordingAudioDeletionJournal(
            meetingIds: meetingIds, sessions: sessions, files: files, managedRootURL: managedRootURL
        )
        try journal.validateVolumes()
        try BatchAudioCleanupService.stagePlannedFiles(files)
    }

    func restore(
        after operationError: any Error,
        restoreFiles: ([BatchAudioCleanupService.StagedFile]) throws -> Void = BatchAudioCleanupService.restoreStagedFiles
    ) throws -> Never {
        do {
            try journal.validateVolumes()
            try restoreFiles(files)
            try journal.remove()
        } catch {
            throw ProjectWorkspaceError.rollbackFailed(operation: operationError.localizedDescription, rollback: error.localizedDescription)
        }
        throw operationError
    }

    func discard(
        removeItem: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) {
        defer { withExtendedLifetime(lease) {} }
        do {
            try journal.validateVolumes()
            try BatchAudioCleanupService.discardStagedFiles(files, removeItem: removeItem)
            try journal.remove()
        } catch {
            // The database already committed; retain the journal for startup cleanup.
            AppLogger(category: "RecordingAudioDeletion").error("Committed audio deletion cleanup deferred: \(AppLogger.fields(error))")
            return
        }
        do {
            try removeEmptySessionDirectories()
        } catch {
            AppLogger(category: "RecordingAudioDeletion").error("Could not remove empty recording directories: \(AppLogger.fields(error))")
        }
    }

    private func removeEmptySessionDirectories() throws {
        // Keep unknown files. Only remove directories containing the now-unused lease file.
        for directory in sessionDirectories {
            let contents = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            if contents.allSatisfy({ $0 == ".lease" }) {
                if contents.contains(".lease") { try FileManager.default.removeItem(at: directory.appending(path: ".lease")) }
                guard rmdir(directory.path) == 0 || errno == ENOTEMPTY || errno == ENOENT else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
    }
}
