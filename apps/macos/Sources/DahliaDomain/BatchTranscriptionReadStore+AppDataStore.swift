import DahliaFoundation
import Foundation

package extension BatchTranscriptionReadStore {
    static func state(meetingId: UUID, dbQueue: AppDataStore) throws -> (BatchTranscriptionState?, [UUID]) {
        try state(meetingId: meetingId, dbQueue: dbQueue.writer)
    }

    nonisolated static func fetchEligibleBatchAudioSessionIds(meetingId: UUID, dbQueue: AppDataStore) throws -> [UUID] {
        try fetchEligibleBatchAudioSessionIds(meetingId: meetingId, dbQueue: dbQueue.writer)
    }

    nonisolated static func fetchRetryableBatchSessionIds(
        meetingId: UUID,
        state: BatchTranscriptionState?,
        dbQueue: AppDataStore?
    ) async throws -> [UUID] {
        try await fetchRetryableBatchSessionIds(meetingId: meetingId, state: state, dbQueue: dbQueue?.writer)
    }
}
