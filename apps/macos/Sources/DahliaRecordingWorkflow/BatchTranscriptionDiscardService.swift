import DahliaDomain
import DahliaFoundation
import Foundation

/// 復旧不能なバッチ録音を破棄し、文字起こし待ちの対象から外す。
package enum BatchTranscriptionDiscardService {
    package static func discardUnprocessedSessionSafely(
        id: UUID,
        expectedWorkspaceId: UUID,
        metadata: RecordingAudioMetadataStore,
        managedRootURL: URL = BatchAudioStorage.managedRootURL
    ) async throws -> Bool {
        let store = try RecordingAudioStore(metadata: metadata, managedRootURL: managedRootURL)
        let claimed = try await metadata.claimUnprocessedDiscard(id: id, expectedWorkspaceId: expectedWorkspaceId)
        guard claimed else { return false }
        try await store.requestPurge(sessionId: id, includeFailed: true)
        return true
    }

    package static func discardFailedSessionSafely(
        id: UUID,
        metadata: RecordingAudioMetadataStore,
        managedRootURL: URL = BatchAudioStorage.managedRootURL
    ) async throws -> Bool {
        let hasSegmentedAudio = try await metadata.hasSegmentedAudio(id: id)
        guard hasSegmentedAudio else { return false }
        let store = try RecordingAudioStore(metadata: metadata, managedRootURL: managedRootURL)
        try await store.requestPurge(sessionId: id, includeFailed: true)
        return try await metadata.claimFailedDiscard(id: id)
    }

}
