import DahliaFoundation
import Foundation

package extension FullTranscriptLoader {
    nonisolated static func summaryInput(
        meetingId: UUID,
        dbQueue: AppDataStore,
        recordingSessions: [RecordingSessionTimeline],
        timeBase: Date
    ) throws -> FullTranscriptSummaryInput {
        try summaryInput(meetingId: meetingId, dbQueue: dbQueue.writer, recordingSessions: recordingSessions, timeBase: timeBase)
    }

    static func segments(meetingId: UUID, dbQueue: AppDataStore) async throws -> [TranscriptSegment] {
        try await segments(meetingId: meetingId, dbQueue: dbQueue.writer)
    }

    static func writePlainText(
        meetingId: UUID,
        dbQueue: AppDataStore,
        recordingSessions: [RecordingSessionTimeline],
        timeBase: Date,
        to url: URL
    ) async throws {
        try await writePlainText(meetingId: meetingId, dbQueue: dbQueue.writer, recordingSessions: recordingSessions, timeBase: timeBase, to: url)
    }
}
