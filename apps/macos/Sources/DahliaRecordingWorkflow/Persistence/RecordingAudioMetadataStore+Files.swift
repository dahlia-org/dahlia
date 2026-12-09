import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension RecordingAudioMetadataStore {
    func segment(id: UUID) async throws -> RecordingAudioSegmentRecord {
        try await database.read { db in
            guard let record = try RecordingAudioSegmentRecord.fetchOne(db, key: id) else {
                throw RecordingAudioStoreError.missingFile
            }
            return record

        }
    }

    func purgeContext(sessionId: UUID) async throws -> (meetingId: UUID, hasUnpurgedSegments: Bool)? {
        try await database.read { db in
            guard let meetingId = try UUID.fetchOne(
                db,
                sql: "SELECT meetingId FROM recording_sessions WHERE id = ?",
                arguments: [sessionId]
            ) else { return nil }
            let hasUnpurgedSegments = try RecordingAudioSegmentRecord
                .filter(Column("recordingSessionId") == sessionId)
                .filter(Column("state") != RecordingAudioSegmentState.purged.rawValue)
                .fetchCount(db) > 0
            return (meetingId, hasUnpurgedSegments)

        }
    }
}
