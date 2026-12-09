import DahliaFoundation
import DahliaStorage
import Dispatch
import Foundation
import GRDB

package extension SearchIndexStore {
    func claimNextJobs(
        cleanupOnly: Bool = false,
        maximumCount: Int = 2,
        allowsSearch: Bool = true
    ) async throws -> [SearchIndexJob]? {
        try await dbQueue.write { db -> [SearchIndexJob]? in
            if !cleanupOnly,
               try String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'") == "pending" {
                return nil
            }
            let now = Date()
            let searchFilter = allowsSearch ? "" : "AND targetKind = 'screenshotAnalysis'"
            let cleanupFilter = cleanupOnly
                ? "AND targetKind IN ('workspaceCleanup', 'meetingCleanup', 'projectCleanup', 'screenshotCleanup')"
                : ""
            guard let firstRow = try Row.fetchOne(
                db,
                sql: """
                SELECT targetKind, targetKey, generation, attempts, captionLanguage
                FROM jobs_background
                WHERE indexKind = 'fts'
                  AND availableAt <= ?
                  AND attempts < 5
                  AND (status = 'pending' OR leaseExpiresAt < ?)
                  \(cleanupFilter)
                  \(searchFilter)
                ORDER BY priority DESC, availableAt, targetKind, targetKey
                LIMIT 1
                """,
                arguments: [now, now]
            ) else { return nil }
            let targetKind: String = firstRow["targetKind"]
            let rows: [Row] = if targetKind == "screenshotAnalysis", !cleanupOnly {
                try Row.fetchAll(
                    db,
                    sql: """
                    SELECT targetKind, targetKey, generation, attempts, captionLanguage
                    FROM jobs_background
                    WHERE indexKind = 'fts' AND targetKind = 'screenshotAnalysis'
                      AND availableAt <= ? AND attempts < 5
                      AND (status = 'pending' OR leaseExpiresAt < ?)
                    ORDER BY priority DESC, availableAt, targetKey
                    LIMIT ?
                    """,
                    arguments: [now, now, min(maximumCount, 2)]
                )
            } else {
                [firstRow]
            }
            let jobs = try rows.map { row in
                try Self.job(from: row, in: db)
            }
            let leaseDuration: TimeInterval = targetKind == "screenshotAnalysis" ? 300 : 60
            for job in jobs {
                try db.execute(
                    sql: """
                    UPDATE jobs_background
                    SET status = 'processing', attempts = attempts + 1, captionLanguage = ?,
                        claimedAt = ?, leaseExpiresAt = ?, updatedAt = ?
                    WHERE indexKind = 'fts' AND targetKind = ? AND targetKey = ? AND generation = ?
                    """,
                    arguments: [
                        job.outputLanguage?.rawValue,
                        now,
                        now.addingTimeInterval(leaseDuration),
                        now,
                        job.targetKind,
                        job.targetID,
                        job.generation,
                    ]
                )
            }
            return jobs
        }
    }

    func complete(_ jobs: [SearchIndexJob]) async throws {
        try await dbQueue.write { db in
            for job in jobs {
                try db.execute(
                    sql: """
                    DELETE FROM jobs_background
                    WHERE indexKind = 'fts' AND targetKind = ? AND targetKey = ? AND generation = ?
                    """,
                    arguments: [job.targetKind, job.targetID, job.generation]
                )
            }
            try db.execute(
                sql: """
                UPDATE search_index_state SET updatedAt = ?
                WHERE indexKind = 'fts'
                """,
                arguments: [Date()]
            )
        }
    }

    func persistRelease(_ release: PendingJobRelease) async throws {
        try await Task(priority: .utility) { [dbQueue] in
            try await dbQueue.write { db in
                for job in release.jobs {
                    try db.execute(
                        sql: """
                        UPDATE jobs_background
                        SET status = 'pending', attempts = max(0, attempts - 1), availableAt = ?,
                            claimedAt = NULL, leaseExpiresAt = NULL, lastErrorCode = ?, updatedAt = ?
                        WHERE indexKind = 'fts' AND targetKind = ? AND targetKey = ? AND generation = ?
                          AND status = 'processing'
                        """,
                        arguments: [release.retryAt, release.errorCode, Date(), job.targetKind, job.targetID, job.generation]
                    )
                }
            }
        }.value
    }

    func recoverLegacyFailure() async throws {
        try await dbQueue.write { db in
            // Older releases persisted only the error type, including transient DB locks.
            try db.execute(sql: """
            UPDATE search_index_state
            SET indexGeneration = indexGeneration + 1, phase = 'pending',
                completedCount = 0, totalCount = 0, lastErrorCode = NULL, updatedAt = ?
            WHERE indexKind = 'fts' AND phase = 'failed' AND lastErrorCode = 'DatabaseError'
            """, arguments: [Date()])
        }
    }

    func clearTransientFailure() async throws {
        try await dbQueue.write { db in
            try db.execute(sql: """
            UPDATE search_index_state SET lastErrorCode = NULL
            WHERE indexKind = 'fts' AND (lastErrorCode LIKE 'sqlite:5:%' OR lastErrorCode LIKE 'sqlite:6:%')
            """)
        }
    }

    func fail(_ job: SearchIndexJob, error: any Error) async throws {
        if job.attempts >= 5 {
            if job.targetKind == "screenshotAnalysis" {
                try await dbQueue.write { db in
                    try db.execute(
                        sql: """
                        UPDATE jobs_background
                        SET status = 'pending', claimedAt = NULL, leaseExpiresAt = NULL,
                            lastErrorCode = ?, updatedAt = ?
                        WHERE indexKind = 'fts' AND targetKind = ? AND targetKey = ? AND generation = ?
                        """,
                        arguments: [
                            Self.errorCode(error), Date(),
                            job.targetKind, job.targetID, job.generation,
                        ]
                    )
                }
                return
            }
            try await dbQueue.write { db in
                try db.execute(
                    sql: """
                    DELETE FROM jobs_background
                    WHERE indexKind = 'fts' AND targetKind = ? AND targetKey = ? AND generation = ?
                    """,
                    arguments: [
                        job.targetKind,
                        job.targetID,
                        job.generation,
                    ]
                )
            }
            throw error
        }
        try await dbQueue.write { db in
            try db.execute(
                sql: """
                UPDATE jobs_background
                SET status = 'pending', availableAt = ?, claimedAt = NULL, leaseExpiresAt = NULL,
                    lastErrorCode = ?, updatedAt = ?
                WHERE indexKind = 'fts' AND targetKind = ? AND targetKey = ? AND generation = ?
                """,
                arguments: [
                    Date().addingTimeInterval(30),
                    Self.errorCode(error),
                    Date(),
                    job.targetKind,
                    job.targetID,
                    job.generation,
                ]
            )
        }
    }

    func recordFailure(_ error: Error, transient: Bool) async throws {
        try await dbQueue.write { db in
            try db.execute(
                sql: """
                UPDATE search_index_state
                SET phase = CASE WHEN ? THEN phase ELSE 'failed' END,
                    lastErrorCode = ?, updatedAt = ? WHERE indexKind = 'fts'
                """,
                arguments: [transient, Self.errorCode(error), Date()]
            )
        }
    }

    func deferScreenshotQueueForPrerequisite(_ error: Error) async throws {
        let retryAt = Date().addingTimeInterval(60)
        try await dbQueue.write { db in
            try db.execute(
                sql: """
                UPDATE jobs_background
                SET status = 'pending',
                    attempts = CASE WHEN status = 'processing' THEN MAX(0, attempts - 1) ELSE attempts END,
                    availableAt = MAX(availableAt, ?),
                    claimedAt = NULL, leaseExpiresAt = NULL, lastErrorCode = ?, updatedAt = ?
                WHERE indexKind = 'fts' AND targetKind = 'screenshotAnalysis'
                  AND (status = 'processing' OR attempts < 5)
                """,
                arguments: [retryAt, Self.errorCode(error), Date()]
            )
        }
    }

    func observeJobs(onChange: @escaping @Sendable () -> Void) -> @Sendable () -> Void {
        let observation = ValueObservation.tracking { db in
            try Int.fetchOne(db, sql: """
            SELECT COUNT(*) + COALESCE(SUM(generation), 0)
            FROM jobs_background WHERE indexKind = 'fts'
            """) ?? 0
        }.removeDuplicates()
        let token = observation.start(
            in: dbQueue.reader, scheduling: .async(onQueue: DispatchQueue(label: "app.dahlia.search-indexer", qos: .utility)),
            onError: { _ in }, onChange: { _ in onChange() }
        )
        return { token.cancel() }
    }

    private static func job(from row: Row, in db: Database) throws -> SearchIndexJob {
        var language: SummaryLanguage? = (row["captionLanguage"] as String?).flatMap(SummaryLanguage.init(rawValue:))
        if language == nil, (row["targetKind"] as String) == "screenshotAnalysis",
           let screenshot = try MeetingScreenshotRecord.fetchOne(db, key: row["targetKey"] as UUID),
           let meeting = try MeetingRecord.fetchOne(db, key: screenshot.meetingId),
           let workspace = try WorkspaceRecord.fetchOne(db, key: meeting.workspaceId) {
            language = workspace.generationSettings.outputLanguage
        }
        let previousAttempts: Int = row["attempts"]
        return SearchIndexJob(
            targetKind: row["targetKind"],
            targetID: row["targetKey"],
            generation: row["generation"],
            attempts: previousAttempts + 1,
            outputLanguage: language
        )
    }

}

package struct PendingJobRelease: Sendable {
    package let jobs: [SearchIndexJob]
    package let retryAt: Date
    package let errorCode: String?
    package init(jobs: [SearchIndexJob], retryAt: Date, errorCode: String?) {
        self.jobs = jobs
        self.retryAt = retryAt
        self.errorCode = errorCode
    }
}

package struct SearchIndexJob: Sendable {
    package let targetKind: String
    package let targetID: UUID
    package let generation: Int
    package let attempts: Int
    package let outputLanguage: SummaryLanguage?
}

package enum SearchIndexError: Error {
    case analyzerMismatch
    case unknownJob(String)

}
