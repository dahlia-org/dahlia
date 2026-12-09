import DahliaFoundation
import Foundation

package extension BatchTranscriptionPersistence {
    static func complete(
        sessionId: UUID,
        meetingId: UUID,
        records: [TranscriptContent],
        completedAt: Date,
        dbQueue: AppDataStore,
        replacingMeeting: Bool = false,
        expectedTranscriptId: UUID? = nil,
        expectedSessions: [RecordingSessionRecord]? = nil,
        runs: [TranscriptMetadata.Run] = []
    ) throws {
        try complete(
            sessionId: sessionId,
            meetingId: meetingId,
            records: records,
            completedAt: completedAt,
            dbQueue: dbQueue.writer,
            replacingMeeting: replacingMeeting,
            expectedTranscriptId: expectedTranscriptId,
            expectedSessions: expectedSessions,
            runs: runs
        )
    }
}
