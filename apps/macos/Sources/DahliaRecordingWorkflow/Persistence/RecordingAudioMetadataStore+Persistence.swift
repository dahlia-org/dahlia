import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension RecordingAudioMetadataStore {
    func purgePendingSegments(sessionId: UUID) async throws -> [RecordingAudioSegmentRecord] {
        try await database.read { db in
            try RecordingAudioSegmentRecord
                .filter(Column("recordingSessionId") == sessionId)
                .filter(Column("state") == RecordingAudioSegmentState.purgePending.rawValue)
                .fetchAll(db)

        }
    }

    func markPurged(segmentId: UUID, purgedAt: Date) async throws {
        try await database.write { db in
            guard var current = try RecordingAudioSegmentRecord.fetchOne(db, key: segmentId),
                  current.state == .purgePending else { return }
            current.state = .purged
            current.purgedAt = purgedAt
            current.updatedAt = purgedAt
            try current.update(db)

        }
    }

    func meetingID(sessionId: UUID) async throws -> UUID {
        try await database.read { db in
            guard let meetingId = try UUID.fetchOne(
                db,
                sql: "SELECT meetingId FROM recording_sessions WHERE id = ?",
                arguments: [sessionId]
            ) else {
                throw RecordingAudioStoreError.missingFile
            }
            return meetingId

        }
    }

    func markReady(
        checkpointRecord: RecordingAudioSegmentRecord,
        persistedStatusCheckpoint: Date,
        finalizedAt: Date
    ) async throws -> RecordingAudioSegmentRecord {
        try await database.write { db in
            guard var current = try RecordingAudioSegmentRecord.fetchOne(db, key: checkpointRecord.id),
                  current.state == .finalizing,
                  current.finalRelativePath == checkpointRecord.finalRelativePath,
                  current.sealedFrameCount != nil,
                  current.byteCount != nil,
                  current.sha256 != nil,
                  current.integrityVerifiedAt != nil else {
                throw RecordingAudioStoreError.invalidState
            }
            current.state = .ready
            // Persist the exact filesystem generation timestamp after publish/chmod. A
            // later write advances ctime even if its user-settable mtime is restored.
            current.integrityVerifiedAt = persistedStatusCheckpoint
            current.finalizedAt = finalizedAt
            current.updatedAt = finalizedAt
            try current.update(db)
            try Self.advanceDurabilityCursor(
                sessionId: current.recordingSessionId,
                source: current.source,
                at: finalizedAt,
                in: db
            )
            return current

        }
    }

    func recordIssue(record: RecordingAudioSegmentRecord, relativePath: String, reason: String, now: Date) async throws {
        try await database.write { db in
            if var existing = try RecordingAudioReconciliationIssueRecord
                .filter(Column("audioSegmentId") == record.id)
                .filter(Column("relativePath") == relativePath)
                .filter(Column("reason") == reason)
                .filter(Column("resolvedAt") == nil)
                .fetchOne(db) {
                existing.lastObservedAt = now
                try existing.update(db)
            } else {
                try RecordingAudioReconciliationIssueRecord(
                    id: .v7(),
                    recordingSessionId: record.recordingSessionId,
                    audioSegmentId: record.id,
                    relativePath: relativePath,
                    reason: reason,
                    firstObservedAt: now,
                    lastObservedAt: now,
                    resolvedAt: nil
                ).insert(db)
            }

        }
    }

    func knownPaths() async throws -> Set<String> {
        try await database.read { db in
            let records = try RecordingAudioSegmentRecord.fetchAll(db)
            return Set(records.flatMap { [$0.partialRelativePath, $0.finalRelativePath] })

        }
    }

    func recordOrphans(orphanPaths: [String], now: Date) async throws {
        try await database.write { db in
            for relativePath in orphanPaths {
                if var existing = try RecordingAudioReconciliationIssueRecord
                    .filter(Column("relativePath") == relativePath)
                    .filter(Column("reason") == "orphanFile")
                    .filter(Column("resolvedAt") == nil)
                    .fetchOne(db) {
                    existing.lastObservedAt = now
                    try existing.update(db)
                } else {
                    try RecordingAudioReconciliationIssueRecord(
                        id: .v7(),
                        recordingSessionId: nil,
                        audioSegmentId: nil,
                        relativePath: relativePath,
                        reason: "orphanFile",
                        firstObservedAt: now,
                        lastObservedAt: now,
                        resolvedAt: nil
                    ).insert(db)
                }
            }

        }
    }
}
