import DahliaDomain
import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension RecordingAudioMetadataStore {
    private static func checkTarget(_ archive: RecordingArchiveRecord, in db: Database) throws {
        guard let current = try RecordingArchiveRecord.fetchOne(db, key: archive.sessionId),
              current.workspaceId == archive.workspaceId else { throw CancellationError() }
    }

    func validatedArchive(sessionId: UUID) async throws -> RecordingArchiveRecord {
        try await database.read { db in
            guard let archive = try RecordingArchiveRecord.fetchOne(db, key: sessionId) else { throw RecordingAudioStoreError.missingFile }
            try Self.checkTarget(archive, in: db)
            return archive

        }
    }

    func selectedLocaleIdentifier(sessionId: UUID) async throws -> String? {
        try await database.read { db in
            let session = try RecordingSessionRecord.fetchOne(db, key: sessionId)
            return session?.batchLanguageDetectionMode == .manual ? session?.batchSelectedLocaleIdentifier : nil

        }
    }

    func validateArchiveTarget(archive: RecordingArchiveRecord) async throws {
        try await database.read { db in
            try Self.checkTarget(archive, in: db)
        }
    }
}
