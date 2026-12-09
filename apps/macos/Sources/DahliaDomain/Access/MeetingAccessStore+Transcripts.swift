import CryptoKit
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB
import GRDBSQLite

extension MeetingAccessStore {
    public func transcript(
        meetingID: UUID,
        fromElapsedSeconds: Double? = nil,
        toElapsedSeconds: Double? = nil,
        limit: Int = 200,
        cursor: String? = nil,
        after: String? = nil,
        recordAccess: Bool = true
    ) throws -> TranscriptPage {
        do {
            let result = try cachedTranscript(
                meetingID: meetingID,
                fromElapsedSeconds: fromElapsedSeconds,
                toElapsedSeconds: toElapsedSeconds,
                limit: limit,
                cursor: cursor, after: after
            )
            if recordAccess { touchText(entity: .transcript, meetingId: meetingID) }
            return result
        } catch TextContentError.incomplete {
            guard let textResolver else { throw TextContentError.incomplete }
            _ = try JSONDecoder().decode(
                TranscriptPage.self,
                from: textResolver(
                    workspaceID,
                    .init(
                        operation: .transcript,
                        meetingId: meetingID,
                        cursor: cursor,
                        limit: limit,
                        fromElapsedSeconds: fromElapsedSeconds,
                        toElapsedSeconds: toElapsedSeconds
                    )
                )
            )
            return try cachedTranscript(
                meetingID: meetingID,
                fromElapsedSeconds: fromElapsedSeconds,
                toElapsedSeconds: toElapsedSeconds,
                limit: limit,
                cursor: cursor,
                after: after
            )
        }
    }

    func touchText(entity: TextContentEntity, meetingId: UUID) {
        _ = try? textResolver?(workspaceID, .init(operation: .touch, meetingId: meetingId, entity: entity))
    }

    private func cachedTranscript(
        meetingID: UUID, fromElapsedSeconds: Double?, toElapsedSeconds: Double?, limit: Int, cursor: String?, after: String?
    ) throws -> TranscriptPage {
        guard after == nil || cursor == nil else { throw TranscriptAfterError.invalid }
        guard (1 ... 500).contains(limit) else {
            throw MeetingAccessError.invalidLimit(maximum: 500)
        }
        try validateTimeRange(from: fromElapsedSeconds, to: toElapsedSeconds)
        let decodedCursor = try cursor.map {
            try TranscriptCursor.decode(
                $0,
                workspaceID: workspaceID,
                meetingID: meetingID,
                fromElapsedSeconds: fromElapsedSeconds,
                toElapsedSeconds: toElapsedSeconds
            )
        }

        return try readAccess.read { db in
            let workspace = try fetchWorkspace(in: db)
            guard try Bool.fetchOne(
                db,
                sql: "SELECT EXISTS(SELECT 1 FROM meetings WHERE id = ? AND workspace_id = ?)",
                arguments: [meetingID, workspaceID]
            ) == true else {
                throw MeetingAccessError.meetingNotFound
            }
            let resident = try TextContentAccess.availability(entity: .transcript, id: meetingID, in: db).revision
            if let expected = decodedCursor?.contentRevision, expected != resident { throw TextContentError.changed }
            let rows = try TextContentAccess.transcriptRows(
                meetingId: meetingID, order: fromElapsedSeconds == nil && toElapsedSeconds == nil ? .chronological : .elapsed,
                fromElapsedSeconds: fromElapsedSeconds, toElapsedSeconds: toElapsedSeconds,
                confirmedOnly: true, limit: nil, in: db
            )
            let entries = rows.map(Self.transcriptEntry(from:))
            var transcript = try Self.transcriptInfo(meetingID: meetingID, in: db)
            let generation = transcript?.id.uuidString ?? "none"
            let start: Int
            if let decodedCursor {
                guard let index = entries.firstIndex(where: { $0.id == decodedCursor.segmentID }) else { throw TextContentError.changed }
                start = index + 1
            } else { start = 0 }
            let page = try TranscriptAfter.page(
                workspaceID: workspaceID,
                meetingID: meetingID,
                from: fromElapsedSeconds,
                to: toElapsedSeconds,
                generation: generation,
                segments: entries,
                after: after,
                start: start,
                limit: limit
            )
            let segments = page.segments
            let hasMore = segments.last.map { $0.id != entries.last?.id } ?? false
            let nextCursor = hasMore ? segments.last.map {
                TranscriptCursor(
                    workspaceID: workspaceID,
                    meetingID: meetingID,
                    startedAt: $0.startedAt,
                    elapsedSeconds: $0.elapsedSeconds,
                    segmentID: $0.id,
                    fromElapsedSeconds: fromElapsedSeconds,
                    toElapsedSeconds: toElapsedSeconds,
                    contentRevision: resident
                ).encoded()
            } : nil
            transcript?.latestSegmentCreatedAt = try Date.fetchOne(
                db,
                sql: "SELECT MAX(createdAt) FROM transcript_segments WHERE meetingId = ?",
                arguments: [meetingID]
            )
            return try TranscriptPage(
                transcript: transcript,
                workspace: workspace,
                meetingID: meetingID,
                segments: segments,
                nextCursor: nextCursor,
                nextAfter: page.next,
                textContent: TextContentAccess.availability(entity: .transcript, id: meetingID, in: db)
            )
        }
    }

    static func transcriptEntry(from row: Row) -> TranscriptEntry {
        let startedAt: Date = row["startTime"]
        let meetingCreatedAt: Date = row["meetingCreatedAt"]
        let sessionStartedAt: Date? = row["sessionStartedAt"]
        let sessionOffsetSeconds: Double? = row["sessionOffsetSeconds"]
        let elapsed: Double = row["elapsedSeconds"]
        return TranscriptEntry(
            id: row["id"],
            text: row["text"],
            speaker: row["speakerLabel"],
            startedAt: startedAt,
            endedAt: row["endTime"],
            elapsedSeconds: max(0, elapsed),
            endedElapsedSeconds: Self.elapsedSeconds(
                at: row["endTime"],
                meetingCreatedAt: meetingCreatedAt,
                sessionStartedAt: sessionStartedAt,
                sessionOffsetSeconds: sessionOffsetSeconds
            ),
            timestamp: Self.timestamp(elapsedSeconds: max(0, elapsed))
        )
    }

    static func elapsedSeconds(
        at date: Date?,
        meetingCreatedAt: Date,
        sessionStartedAt: Date?,
        sessionOffsetSeconds: Double?
    ) -> Double? {
        guard let date else { return nil }
        let elapsed = if let sessionStartedAt, let sessionOffsetSeconds {
            sessionOffsetSeconds + date.timeIntervalSince(sessionStartedAt)
        } else {
            date.timeIntervalSince(meetingCreatedAt)
        }
        return (max(0, elapsed) * 1000).rounded() / 1000
    }

    static func elapsedSecondsSQL(timestampColumn: String) -> String {
        """
        MAX(0, ROUND(CASE
            WHEN sessions.startedAt IS NOT NULL AND sessions.offsetSeconds IS NOT NULL
            THEN sessions.offsetSeconds
                + (julianday(\(timestampColumn)) - julianday(sessions.startedAt)) * 86400.0
            ELSE (julianday(\(timestampColumn)) - julianday(meetings.createdAt)) * 86400.0
        END, 3))
        """
    }

    static func timestamp(elapsedSeconds: Double) -> String {
        let totalSeconds = max(0, Int(elapsedSeconds))
        return String(
            format: "%02d:%02d:%02d",
            totalSeconds / 3600,
            (totalSeconds % 3600) / 60,
            totalSeconds % 60
        )
    }

    func validateTimeRange(from: Double?, to: Double?) throws {
        let hasValidBounds = if let from, let to { from < to } else { true }
        guard from.map({ $0.isFinite && $0 >= 0 }) ?? true,
              to.map({ $0.isFinite && $0 >= 0 }) ?? true,
              hasValidBounds else {
            throw MeetingAccessError.invalidTimeRange
        }
    }
}

struct MeetingCursorFilterScope: Codable {
    let query: String?
    let simple: Bool
    let project: String?
    let projectID: UUID?
    let icalUID: String?
    let attendee: String?
    let createdFrom: Date?
    let createdBefore: Date?
}

extension MeetingAccessStore {
    // IDs may belong to different meetings of this workspace. An ID that fails is reported in `errors` without
    // failing the others; nil marks an ID the caller sent in an invalid form. Without `includeImages`, image bytes
    // are not read and a missing original only omits its file path.

    private static func transcriptInfo(meetingID: UUID, in db: Database) throws -> TranscriptInfo? {
        let transcriptJSON = try String.fetchOne(db, sql: "SELECT infoJSON FROM transcripts WHERE meetingId = ?", arguments: [meetingID])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try transcriptJSON.map { try decoder.decode(TranscriptInfo.self, from: Data($0.utf8)) }
    }

}
