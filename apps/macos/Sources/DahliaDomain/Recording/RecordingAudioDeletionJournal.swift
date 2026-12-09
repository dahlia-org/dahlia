import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Written before the first rename, so SQLite remains the commit decision after process exit.
struct RecordingAudioDeletionJournal: Sendable {
    private struct Plan: Codable {
        let meetingIds: Set<UUID>
        let sessions: [RecordingAudioFileLease.Session]
        let files: [BatchAudioCleanupService.StagedFile]
    }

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
        let plan = Plan(meetingIds: meetingIds, sessions: sessions, files: files)
        try JSONEncoder().encode(plan).write(to: directory.appending(path: "plan.json"), options: .atomic)
    }

    func remove() throws {
        defer { withExtendedLifetime(lock) {} }
        try FileManager.default.removeItem(at: directory)
    }

    static func recover(database: any WriteDatabase, managedRootURL: URL) throws {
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
                try BatchAudioCleanupService.restoreStagedFiles(plan.files)
                try FileManager.default.removeItem(at: directory)
            } else {
                do {
                    try BatchAudioCleanupService.discardStagedFiles(plan.files)
                    try FileManager.default.removeItem(at: directory)
                } catch {
                    AppLogger(category: "RecordingAudioDeletion").error("Committed audio deletion cleanup deferred: \(error)")
                }
            }
        }
    }

    private static func root(_ managedRootURL: URL) -> URL {
        managedRootURL.appending(path: ".parent-deletions", directoryHint: .isDirectory)
    }
}
