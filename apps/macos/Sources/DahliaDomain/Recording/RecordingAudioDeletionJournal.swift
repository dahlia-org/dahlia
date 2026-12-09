import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// A postcommit cleanup intent. Originals never move while database rows can survive.
struct RecordingAudioDeletionJournal: Sendable {
    struct Volume: Codable, Hashable, Sendable {
        let url: URL
        let uuid: String?

        init(containing file: URL) throws {
            var file = file
            file.removeAllCachedResourceValues()
            guard var volume = try file.resourceValues(forKeys: [.volumeURLKey]).volume else {
                throw RecordingAudioStoreError.storageUnavailable
            }
            volume.removeAllCachedResourceValues()
            url = volume.standardizedFileURL
            uuid = try volume.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        }

        func validate() throws {
            guard let uuid, !uuid.isEmpty, try Self(containing: url) == self else {
                throw RecordingAudioStoreError.storageUnavailable
            }
        }
    }

    private struct Plan: Codable, Sendable {
        let meetingIds: Set<UUID>
        let sessions: [RecordingAudioFileLease.Session]
        let files: [BatchAudioCleanupService.DeletionFile]
        let volumes: Set<Volume>

        func discard(
            at directory: URL,
            validateVolume: (Volume) throws -> Void,
            removeItem: (URL) throws -> Void
        ) throws {
            try volumes.forEach(validateVolume)
            try BatchAudioCleanupService.discardFiles(files, removeItem: removeItem)
            try volumes.forEach(validateVolume)
            try FileManager.default.removeItem(at: directory)
        }
    }

    private let plan: Plan
    private let directory: URL
    private let lock: AdvisoryFileLock

    init(
        meetingIds: Set<UUID>,
        sessions: [RecordingAudioFileLease.Session],
        files: [BatchAudioCleanupService.DeletionFile],
        managedRootURL: URL
    ) throws {
        directory = Self.root(managedRootURL).appending(path: UUID().uuidString, directoryHint: .isDirectory)
        lock = try AdvisoryFileLock.acquire(at: directory.appending(path: ".lease"))
        let volumes = try Set(files.map { try Volume(containing: $0.url.deletingLastPathComponent()) })
        plan = Plan(meetingIds: meetingIds, sessions: sessions, files: files, volumes: volumes)
        try JSONEncoder().encode(plan).write(to: directory.appending(path: "plan.json"), options: .atomic)
    }

    func cancel() {
        defer { withExtendedLifetime(lock) {} }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            Self.logDeferred(error)
        }
    }

    @discardableResult
    func discard(
        validateVolume: (Volume) throws -> Void = { try $0.validate() },
        removeItem: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    ) -> Bool {
        defer { withExtendedLifetime(lock) {} }
        do {
            try plan.discard(at: directory, validateVolume: validateVolume, removeItem: removeItem)
            return true
        } catch {
            Self.logDeferred(error)
            return false
        }
    }

    static func recover(
        database: any WriteDatabase,
        managedRootURL: URL,
        validateVolume: (Volume) throws -> Void = { try $0.validate() }
    ) {
        do {
            let directories = try FileManager.default.contentsOfDirectory(at: root(managedRootURL), includingPropertiesForKeys: nil)
            for directory in directories {
                do {
                    try replay(at: directory, database: database, managedRootURL: managedRootURL, validateVolume: validateVolume)
                } catch AdvisoryFileLockError.alreadyLocked {
                    continue
                } catch RecordingAudioStoreError.activeSession {
                    continue
                } catch {
                    logDeferred(error)
                }
            }
        } catch CocoaError.fileReadNoSuchFile {
            return
        } catch {
            logDeferred(error)
        }
    }

    private static func replay(
        at directory: URL,
        database: any WriteDatabase,
        managedRootURL: URL,
        validateVolume: (Volume) throws -> Void
    ) throws {
        let lock = try AdvisoryFileLock.acquire(at: directory.appending(path: ".lease"))
        defer { withExtendedLifetime(lock) {} }
        let planURL = directory.appending(path: "plan.json")
        guard FileManager.default.fileExists(atPath: planURL.path) else { return }
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: planURL))
        let hasSurvivingMeeting = try database.read { db in
            try MeetingRecord.filter(plan.meetingIds.contains(Column("id"))).fetchCount(db) > 0
        }
        if hasSurvivingMeeting {
            // The transaction did not commit. Originals were never moved, even if their volume is offline.
            try FileManager.default.removeItem(at: directory)
            return
        }
        let sessionLease = try RecordingAudioFileLease.acquireParentDeletionLease(sessions: plan.sessions, managedRootURL: managedRootURL)
        defer { withExtendedLifetime(sessionLease) {} }
        try plan.discard(at: directory, validateVolume: validateVolume, removeItem: { try FileManager.default.removeItem(at: $0) })
    }

    private static func logDeferred(_ error: any Error) {
        AppLogger(category: "RecordingAudioDeletion").error("Audio deletion cleanup deferred: \(AppLogger.fields(error))")
    }

    private static func root(_ managedRootURL: URL) -> URL {
        managedRootURL.appending(path: ".parent-deletions", directoryHint: .isDirectory)
    }
}
