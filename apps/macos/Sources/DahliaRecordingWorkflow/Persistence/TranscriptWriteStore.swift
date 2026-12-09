import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// A finalized batch and its translations commit together before the admission queue releases them.
package struct TranscriptWriteStore: Sendable {
    private let database: any WriteDatabase
    package init(database: any WriteDatabase) { self.database = database }

    package func append(
        records: [TranscriptContent], translationUpdates: [UUID: String], meetingId: UUID, recordingSessionId: UUID
    ) async throws {
        try await database.write { db in
            for record in records {
                try record.insert(db)
            }
            if !records.isEmpty, try MeetingRecord.exists(db, key: meetingId) {
                guard let transcript = try TranscriptRecord.fetchOne(db, key: meetingId),
                      transcript.sessionId == recordingSessionId else { throw TextContentError.changed }
                guard try transcript.info.endedAt == nil else { throw TextContentError.changed }
            }
            for (id, translatedText) in translationUpdates {
                try TranscriptSegmentRecord.updateTranslatedText(
                    translatedText,
                    id: id,
                    in: db
                )
            }
        }
    }
}
