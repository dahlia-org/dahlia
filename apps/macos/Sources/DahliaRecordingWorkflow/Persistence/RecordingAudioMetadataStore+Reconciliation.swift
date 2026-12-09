import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension RecordingAudioMetadataStore {
    func setRecoveredPath(segmentId: UUID, recoveredRelativePath: String) async throws {
        try await database.write { db in
            guard var current = try RecordingAudioSegmentRecord.fetchOne(db, key: segmentId),
                  current.state == .finalizing else {
                throw RecordingAudioStoreError.invalidState
            }
            current.finalRelativePath = recoveredRelativePath
            current.updatedAt = .now
            try current.update(db)

        }
    }
}
