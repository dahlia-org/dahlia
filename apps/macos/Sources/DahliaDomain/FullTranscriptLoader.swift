import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct FullTranscriptSummaryInput: Sendable {
    package let segments: [TranscriptSegment]
    package let text: String

    package init(segments: [TranscriptSegment], text: String) {
        self.segments = segments
        self.text = text
    }
}

/// Bounded UI projection を経由せず、全文利用機能へ SQLite の全セグメントを供給する。
package enum FullTranscriptLoader {
    package nonisolated static func summaryInput(
        meetingId: UUID,
        dbQueue: any WriteDatabase,
        recordingSessions: [RecordingSessionTimeline],
        timeBase: Date
    ) throws -> FullTranscriptSummaryInput {
        let segments = try loadSegments(meetingId: meetingId, dbQueue: dbQueue)
        return FullTranscriptSummaryInput(
            segments: segments,
            text: TranscriptTextFormatter.summaryText(
                segments: segments,
                recordingSessions: recordingSessions,
                timeBase: timeBase
            )
        )
    }

    package nonisolated static func plainText(
        meetingId: UUID,
        dbQueue: any WriteDatabase,
        recordingSessions: [RecordingSessionTimeline],
        timeBase: Date
    ) throws -> String {
        let segments = try loadSegments(meetingId: meetingId, dbQueue: dbQueue)
        return TranscriptTextFormatter.plainText(
            segments: segments,
            recordingSessions: recordingSessions,
            timeBase: timeBase
        )
    }

    @concurrent package static func segments(meetingId: UUID, dbQueue: any WriteDatabase) async throws -> [TranscriptSegment] {
        try loadSegments(meetingId: meetingId, dbQueue: dbQueue)
    }

    @concurrent package static func writePlainText(
        meetingId: UUID,
        dbQueue: any WriteDatabase,
        recordingSessions: [RecordingSessionTimeline],
        timeBase: Date,
        to url: URL
    ) async throws {
        let text = try plainText(meetingId: meetingId, dbQueue: dbQueue, recordingSessions: recordingSessions, timeBase: timeBase)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private nonisolated static func loadSegments(
        meetingId: UUID,
        dbQueue: any WriteDatabase
    ) throws -> [TranscriptSegment] {
        try MeetingReadStore(database: dbQueue)
            .fetchSegments(forMeetingId: meetingId)
            .map(TranscriptSegment.init(from:))
    }
}
