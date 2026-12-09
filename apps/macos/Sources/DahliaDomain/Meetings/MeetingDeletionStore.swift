import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Parent deletion preserves originals until commit and owns deferred audio cleanup.
package struct MeetingDeletionStore: Sendable {
    private let database: any WriteDatabase

    package init(database: any WriteDatabase) { self.database = database }

    package func deleteMeeting(id: UUID, managedRootURL: URL = BatchAudioStorage.managedRootURL) async throws {
        try await deleteMeetings(ids: [id], managedRootURL: managedRootURL)
    }

    @concurrent
    package func recoverInterruptedAudioDeletions(managedRootURL: URL = BatchAudioStorage.managedRootURL) async {
        RecordingAudioDeletionJournal.recover(database: database, managedRootURL: managedRootURL)
    }

    @concurrent
    package func deleteMeetings(ids: Set<UUID>, managedRootURL: URL = BatchAudioStorage.managedRootURL) async throws {
        guard !ids.isEmpty else { return }
        let audio = try RecordingAudioDeletion(meetingIds: ids, database: database, managedRootURL: managedRootURL)
        do {
            try await database.write { db in
                _ = try MeetingRecord.filter(ids.contains(Column("id"))).deleteAll(db)
            }
        } catch {
            try audio.cancel(after: error)
        }
        audio.discard()
    }

    @concurrent
    package func deleteWorkspace(id: UUID, managedRootURL: URL = BatchAudioStorage.managedRootURL) async throws {
        let ids = try await database.read { db in
            try UUID.fetchSet(db, sql: "SELECT id FROM meetings WHERE workspace_id = ?", arguments: [id])
        }
        let audio = try RecordingAudioDeletion(
            meetingIds: ids, database: database, managedRootURL: managedRootURL, includeWorkspaceAudio: false
        )
        do {
            try await database.write { db in
                try WorkspaceStore.deleteWorkspaceRows(id: id, in: db)
            }
        } catch {
            try audio.cancel(after: error)
        }
        audio.discard()
    }
}
