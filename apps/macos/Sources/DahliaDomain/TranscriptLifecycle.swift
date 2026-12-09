import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension TranscriptRecord {
    static func current(_ meetingId: UUID, in db: Database) throws -> TranscriptInfo? {
        guard var info = try fetchOne(db, key: meetingId)?.info else { return nil }
        if try db.columns(in: "transcript_segments").contains(where: { $0.name == "createdAt" }),
           try [.ready, .stale, .empty].contains(TextContentAccess.availability(entity: .transcript, id: meetingId, in: db).state) {
            info.latestSegmentCreatedAt = try Date.fetchOne(
                db,
                sql: "SELECT MAX(createdAt) FROM transcript_segments WHERE meetingId = ?",
                arguments: [meetingId]
            )
        }
        return info
    }

    static func beginLive(_ session: RecordingSessionRecord, liveDraft: Bool = false, in db: Database) throws {
        guard session.transcriptionMode == .realtime || liveDraft else { return }
        try TextContentAccess.requireComplete(entity: .transcript, id: session.meetingId, in: db)
        let previousRecord = try fetchOne(db, key: session.meetingId)
        let previous = try previousRecord?.info
        if let previousSessionId = previousRecord?.sessionId, previousSessionId != session.id,
           let previousSession = try RecordingSessionRecord.fetchOne(db, key: previousSessionId), previousSession.endedAt == nil {
            throw TextContentError.changed
        }
        let hasText = try TranscriptSegmentRecord.filter(Column("meetingId") == session.meetingId).fetchCount(db) > 0
        guard try RecordingSessionRecord.filter(Column("meetingId") == session.meetingId)
            .filter(Column("id") != session.id).filter(Column("endedAt") == nil)
            .filter(sql: RecordingSessionRecord.hasRecordingEvidenceSQL).fetchCount(db) == 0 else { throw TextContentError.changed }
        guard liveDraft || !hasText || previous?.metadata?.usesAppleModel("apple-speech-live") == true else {
            throw TranscriptVersionError.fullTranscriptionUnavailable
        }
        var metadata = TranscriptMetadata(provider: "apple", model: "apple-speech-live", runs: hasText ? previous?.metadata?.runs ?? [] : [])
        let startedAt = Date.now
        metadata.runs.append(.init(startedAt: startedAt, recordingSessionId: session.id))
        let info = TranscriptInfo(id: .v7(), startedAt: startedAt, endedAt: nil, metadata: metadata)
        try Self(meetingId: session.meetingId, sessionId: session.id, info: info).save(db)
    }

    static func finishLive(
        meetingId: UUID,
        sessionId: UUID,
        at date: Date?,
        in db: Database
    ) throws {
        guard let record = try fetchOne(db, key: meetingId), record.sessionId == sessionId else { return }
        var info = try record.info
        guard info.endedAt == nil else { return }
        info.endedAt = date
        if let last = info.metadata?.runs.indices.last { info.metadata?.runs[last].completedAt = info.endedAt }
        try Self(meetingId: meetingId, info: info).save(db)
    }
}

package enum TranscriptVersionError: LocalizedError {
    case fullTranscriptionUnavailable
    package var errorDescription: String? { L10n.transcriptFullTranscriptionUnavailable }
}
