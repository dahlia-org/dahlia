import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension RecordingAudioMetadataStore {
    func createSegment(
        record: RecordingAudioSegmentRecord,
        range: RecordingAudioSegmentRangeRecord,
        progress: RecordingAudioSourceProgressRecord,
        sessionId: UUID,
        source: RecordingAudioSource,
        isRequiredSource: Bool,
        now: Date
    ) async throws {
        try await database.write { db in
            try record.insert(db)
            try range.insert(db)
            if var existing = try RecordingAudioSourceProgressRecord.fetchOne(
                db,
                key: ["recordingSessionId": sessionId, "source": source]
            ) {
                // Once a source participates in the required set, reconfiguration and
                // later segments must never remove it or reset its durability cursor.
                existing.isRequired = existing.isRequired || isRequiredSource
                existing.captureState = .active
                existing.failureCode = nil
                existing.updatedAt = now
                try existing.update(db)
            } else {
                try progress.insert(db)
            }

        }
    }

    func nextSegmentIndex(sessionId: UUID, source: RecordingAudioSource) async throws -> Int {
        try await database.read { db in
            let maximum = try Int.fetchOne(
                db,
                sql: """
                SELECT MAX(segmentIndex)
                FROM recording_audio_segments
                WHERE recordingSessionId = ? AND source = ?
                """,
                arguments: [sessionId, source.rawValue]
            )
            return maximum.map { $0 + 1 } ?? 0

        }
    }

    func markFinalizing(segmentId: UUID, sealedFrameCount: Int64, sessionEndOffsetSeconds: TimeInterval, now: Date) async throws {
        try await database.write { db in
            guard var record = try RecordingAudioSegmentRecord.fetchOne(db, key: segmentId),
                  record.state == .recording else {
                throw RecordingAudioStoreError.invalidState
            }
            record.state = .finalizing
            record.sealedFrameCount = sealedFrameCount
            record.sessionEndOffsetSeconds = max(record.sessionStartOffsetSeconds, sessionEndOffsetSeconds)
            record.finalizationStartedAt = now
            record.updatedAt = now
            try record.update(db)

            let ranges = try RecordingAudioSegmentRangeRecord
                .filter(Column("audioSegmentId") == segmentId)
                .filter(Column("frameCount") == nil)
                .fetchAll(db)
            for var range in ranges {
                range.frameCount = max(0, sealedFrameCount - range.startFrame)
                range.updatedAt = now
                try range.update(db)
            }

        }
    }

    func rotateLocaleRanges(boundaries: [RecordingAudioRangeBoundary], localeIdentifier: String, now: Date) async throws {
        try await database.write { db in
            for boundary in boundaries {
                guard let segment = try RecordingAudioSegmentRecord.fetchOne(db, key: boundary.segmentId),
                      segment.source == boundary.source,
                      segment.state == .recording else {
                    throw RecordingAudioStoreError.invalidState
                }
                let openRanges = try RecordingAudioSegmentRangeRecord
                    .filter(Column("audioSegmentId") == boundary.segmentId)
                    .filter(Column("frameCount") == nil)
                    .fetchAll(db)
                var reusedOpenRange = false
                for var range in openRanges {
                    if range.startFrame == boundary.frame {
                        range.localeIdentifier = localeIdentifier
                        reusedOpenRange = true
                    } else {
                        range.frameCount = max(0, boundary.frame - range.startFrame)
                    }
                    range.updatedAt = now
                    try range.update(db)
                }
                guard !reusedOpenRange else { continue }
                let range = RecordingAudioSegmentRangeRecord(
                    id: .v7(),
                    audioSegmentId: boundary.segmentId,
                    startFrame: boundary.frame,
                    frameCount: nil,
                    sessionOffsetSeconds: boundary.sessionOffsetSeconds,
                    localeIdentifier: localeIdentifier,
                    createdAt: now,
                    updatedAt: now
                )
                try range.insert(db)
            }

        }
    }

    func checkpointIntegrity(segmentId: UUID, byteCount: Int64, sha256: Data, verifiedAt: Date) async throws {
        try await database.write { db in
            guard var current = try RecordingAudioSegmentRecord.fetchOne(db, key: segmentId),
                  current.state == .finalizing else {
                throw RecordingAudioStoreError.invalidState
            }
            current.byteCount = byteCount
            current.sha256 = sha256
            current.integrityVerifiedAt = verifiedAt
            current.updatedAt = verifiedAt
            try current.update(db)

        }
    }

    func fail(segmentId: UUID, stage: String, code: String, now: Date) async throws {
        try await database.write { db in
            guard var record = try RecordingAudioSegmentRecord.fetchOne(db, key: segmentId),
                  record.state != .purged else { return }
            record.state = .failed
            record.failureStage = stage
            record.failureCode = code
            record.updatedAt = now
            try record.update(db)
            try Self.advanceDurabilityCursor(
                sessionId: record.recordingSessionId,
                source: record.source,
                at: now,
                in: db
            )
            if var progress = try RecordingAudioSourceProgressRecord.fetchOne(
                db,
                key: ["recordingSessionId": record.recordingSessionId, "source": record.source]
            ) {
                progress.captureState = .failed
                progress.failureCode = code
                progress.updatedAt = now
                try progress.update(db)
            }

        }
    }

    func markSourceEnded(sessionId: UUID, source: RecordingAudioSource, now: Date) async throws {
        try await database.write { db in
            guard var progress = try RecordingAudioSourceProgressRecord.fetchOne(
                db,
                key: ["recordingSessionId": sessionId, "source": source]
            ), progress.captureState != .failed else { return }
            progress.captureState = .ended
            progress.updatedAt = now
            try progress.update(db)

        }
    }

    func fullyDurableThroughOffsetSeconds(sessionId: UUID) async throws -> TimeInterval {
        try await database.read { db in
            try Double.fetchOne(
                db,
                sql: """
                SELECT MIN(durableThroughOffsetSeconds)
                FROM recording_audio_source_progress
                WHERE recordingSessionId = ? AND isRequired = 1
                """,
                arguments: [sessionId]
            ) ?? 0

        }
    }

    func hasFailedSegments(sessionId: UUID) async throws -> Bool {
        try await database.read { db in
            try RecordingAudioSegmentRecord
                .filter(Column("recordingSessionId") == sessionId)
                .filter(Column("state") == RecordingAudioSegmentState.failed.rawValue)
                .fetchCount(db) > 0

        }
    }
}
