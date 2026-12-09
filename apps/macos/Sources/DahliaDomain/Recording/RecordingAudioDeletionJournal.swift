import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Written before the first rename, so SQLite remains the commit decision after process exit.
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
            // An unmounted volume's directory can still exist on its parent filesystem.
            guard try Self(containing: url) == self else { throw RecordingAudioStoreError.storageUnavailable }
        }
    }

    private struct Plan: Codable, Sendable {
        let meetingIds: Set<UUID>
        let sessions: [RecordingAudioFileLease.Session]
        let files: [BatchAudioCleanupService.StagedFile]
        let volumes: Set<Volume>

        func remove(at directory: URL, validateVolume: (Volume) throws -> Void) throws {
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
        files: [BatchAudioCleanupService.StagedFile],
        managedRootURL: URL
    ) throws {
        directory = Self.root(managedRootURL).appending(path: UUID().uuidString, directoryHint: .isDirectory)
        lock = try AdvisoryFileLock.acquire(at: directory.appending(path: ".lease"))
        let volumes = try Set(files.map { try Volume(containing: $0.originalURL.deletingLastPathComponent()) })
        plan = Plan(meetingIds: meetingIds, sessions: sessions, files: files, volumes: volumes)
        try JSONEncoder().encode(plan).write(to: directory.appending(path: "plan.json"), options: .atomic)
    }

    func validateVolumes() throws {
        try plan.volumes.forEach { try $0.validate() }
    }

    func remove(validateVolume: (Volume) throws -> Void = { try $0.validate() }) throws {
        defer { withExtendedLifetime(lock) {} }
        try plan.remove(at: directory, validateVolume: validateVolume)
    }

    static func recover(
        database: any WriteDatabase,
        managedRootURL: URL,
        validateVolume: (Volume) throws -> Void = { try $0.validate() }
    ) throws {
        let root = root(managedRootURL)
        let directories: [URL]
        do {
            directories = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile {
            return
        }
        for directory in directories {
            let lock: AdvisoryFileLock
            do {
                lock = try AdvisoryFileLock.acquire(at: directory.appending(path: ".lease"))
            } catch AdvisoryFileLockError.alreadyLocked {
                continue
            }
            defer { withExtendedLifetime(lock) {} }
            let planURL = directory.appending(path: "plan.json")
            // No audio has moved until the complete plan has been published atomically.
            guard FileManager.default.fileExists(atPath: planURL.path) else { continue }
            let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: planURL))
            let sessionLease: RecordingAudioFileLease.Lease
            do {
                sessionLease = try RecordingAudioFileLease.acquireParentDeletionLease(sessions: plan.sessions, managedRootURL: managedRootURL)
            } catch RecordingAudioStoreError.activeSession {
                continue
            }
            defer { withExtendedLifetime(sessionLease) {} }
            let hasSurvivingMeeting = try database.read { db in
                try MeetingRecord.filter(plan.meetingIds.contains(Column("id"))).fetchCount(db) > 0
            }
            if hasSurvivingMeeting {
                // Restore must succeed before ordinary reconciliation can inspect the original paths.
                try plan.volumes.forEach(validateVolume)
                try BatchAudioCleanupService.restoreStagedFiles(plan.files)
                try plan.remove(at: directory, validateVolume: validateVolume)
            } else {
                do {
                    try plan.volumes.forEach(validateVolume)
                    try BatchAudioCleanupService.discardStagedFiles(plan.files)
                    try plan.remove(at: directory, validateVolume: validateVolume)
                } catch {
                    AppLogger(category: "RecordingAudioDeletion").error("Committed audio deletion cleanup deferred: \(AppLogger.fields(error))")
                }
            }
        }
    }

    private static func root(_ managedRootURL: URL) -> URL {
        managedRootURL.appending(path: ".parent-deletions", directoryHint: .isDirectory)
    }
}
