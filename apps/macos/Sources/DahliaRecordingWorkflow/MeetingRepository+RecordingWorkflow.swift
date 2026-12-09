import DahliaDomain
import DahliaFoundation
import Foundation

package extension MeetingRepository {
    nonisolated func deleteWorkspaceSafely(
        id: UUID,
        managedRootURL: URL = BatchAudioStorage.managedRootURL
    ) async throws {
        try await deletions.deleteWorkspace(id: id, managedRootURL: managedRootURL)
    }

    nonisolated func deleteMeetingSafely(
        id: UUID,
        managedRootURL: URL = BatchAudioStorage.managedRootURL
    ) async throws {
        try await deletions.deleteMeetings(ids: [id], managedRootURL: managedRootURL)
    }

    func discardFailedBatchSessionSafely(
        id: UUID,
        managedRootURL: URL = BatchAudioStorage.managedRootURL
    ) async throws -> Bool {
        try await BatchTranscriptionDiscardService.discardFailedSessionSafely(
            id: id,
            metadata: recordingAudioMetadata,
            managedRootURL: managedRootURL
        )
    }

    func discardUnprocessedBatchSessionSafely(
        id: UUID,
        expectedWorkspaceId: UUID,
        managedRootURL: URL = BatchAudioStorage.managedRootURL
    ) async throws -> Bool {
        try await BatchTranscriptionDiscardService.discardUnprocessedSessionSafely(
            id: id,
            expectedWorkspaceId: expectedWorkspaceId,
            metadata: recordingAudioMetadata,
            managedRootURL: managedRootURL
        )
    }

    nonisolated func deleteMeetingsSafely(
        ids: Set<UUID>,
        managedRootURL: URL = BatchAudioStorage.managedRootURL
    ) async throws {
        try await deletions.deleteMeetings(ids: ids, managedRootURL: managedRootURL)
    }

}
