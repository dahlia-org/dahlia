import DahliaFoundation
import Darwin
import Foundation

/// Shared filesystem leases used by capture, transcription, and parent deletion.
package enum RecordingAudioFileLease {
    package struct Session: Codable, Sendable {
        package let meetingId: UUID
        package let sessionId: UUID

        package init(meetingId: UUID, sessionId: UUID) {
            self.meetingId = meetingId
            self.sessionId = sessionId
        }
    }

    package struct Lease: Sendable {
        let locks: [AdvisoryFileLock]
    }

    package static func sessionDirectoryURL(
        meetingId: UUID,
        sessionId: UUID,
        managedRootURL: URL
    ) -> URL {
        managedRootURL
            .appending(path: meetingId.uuidString, directoryHint: .isDirectory)
            .appending(path: sessionId.uuidString, directoryHint: .isDirectory)
    }

    package static func acquireTemporaryLease(at url: URL) throws -> AdvisoryFileLock {
        do {
            return try AdvisoryFileLock.acquire(at: url)
        } catch AdvisoryFileLockError.alreadyLocked {
            throw RecordingAudioStoreError.activeSession
        } catch {
            throw RecordingAudioStoreError.storageUnavailable
        }
    }

    package static func ensureDirectory(at url: URL) throws {
        var info = stat()
        if lstat(url.path, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFDIR else {
                throw RecordingAudioStoreError.invalidPath
            }
        }
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            throw RecordingAudioStoreError.invalidPath
        }
        try setPOSIXPermissionsIfNeeded(at: url, permissions: 0o700)
    }

    package static func parentPathContainsSymbolicLink(_ fileURL: URL, stoppingAt rootURL: URL) throws -> Bool {
        var current = fileURL.deletingLastPathComponent()
        while current.path != rootURL.path {
            var info = stat()
            if lstat(current.path, &info) == 0, info.st_mode & S_IFMT == S_IFLNK {
                return true
            }
            let parent = current.deletingLastPathComponent()
            guard parent.path != current.path else { return true }
            current = parent
        }
        return false
    }

    package static func setPOSIXPermissionsIfNeeded(at url: URL, permissions: mode_t) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw RecordingAudioStoreError.storageUnavailable
        }
        guard info.st_mode & mode_t(0o7777) != permissions else { return }
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: permissions)],
            ofItemAtPath: url.path
        )
    }

    package static func acquireParentDeletionLease(
        sessions: [Session],
        managedRootURL: URL
    ) throws -> Lease {
        guard !sessions.isEmpty else { return Lease(locks: []) }
        let managedRootURL = managedRootURL.standardizedFileURL
        try ensureDirectory(at: managedRootURL)

        var locks: [AdvisoryFileLock] = []
        for session in sessions.sorted(by: { $0.sessionId.uuidString < $1.sessionId.uuidString }) {
            let directoryURL = sessionDirectoryURL(
                meetingId: session.meetingId,
                sessionId: session.sessionId,
                managedRootURL: managedRootURL
            )
            guard try !parentPathContainsSymbolicLink(directoryURL, stoppingAt: managedRootURL) else {
                throw RecordingAudioStoreError.invalidPath
            }
            try ensureDirectory(at: directoryURL)
            try locks.append(acquireTemporaryLease(at: directoryURL.appending(path: ".lease")))
        }
        return Lease(locks: locks)
    }
}
