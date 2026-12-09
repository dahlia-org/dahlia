import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension SearchIndexStore {
    internal nonisolated static func enqueueRebuild(in db: Database) throws {
        try db.execute(
            sql: """
            UPDATE jobs_background
            SET status = 'pending', attempts = 0, availableAt = ?, claimedAt = NULL,
                leaseExpiresAt = NULL, lastErrorCode = NULL, updatedAt = ?
            WHERE indexKind = 'fts' AND targetKind = 'screenshotAnalysis' AND attempts >= 5
            """,
            arguments: [Date(), Date()]
        )
        try db.execute(
            sql: """
            UPDATE search_index_state
            SET indexGeneration = indexGeneration + 1,
                phase = 'pending', completedCount = 0, totalCount = 0,
                lastErrorCode = NULL, updatedAt = ?
            WHERE indexKind = 'fts'
            """,
            arguments: [Date()]
        )
    }

    func indexPhase() async throws -> String? {
        try await dbQueue.read { db in
            try String.fetchOne(db, sql: "SELECT phase FROM search_index_state WHERE indexKind = 'fts'")
        }
    }

    internal func incrementRebuildProgress(by count: Int = 1) async throws {
        try await dbQueue.write { db in
            try db.execute(
                sql: """
                UPDATE search_index_state
                SET completedCount = min(totalCount, completedCount + ?), updatedAt = ?
                WHERE indexKind = 'fts'
                """,
                arguments: [count, Date()]
            )
        }
    }

    func currentGeneration() async throws -> Int {
        try await dbQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT indexGeneration FROM search_index_state WHERE indexKind = 'fts'") ?? 1
        }
    }

    func analyzerConfiguration() async throws -> DictionaryConfiguration {
        try await dbQueue.read { db in
            _ = try db.makeTokenizer(SearchFTS5Tokenizer.tokenizerDescriptor())
            let configuration = try SearchDictionaryConfiguration.read(in: db)
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT analyzerVersion, analyzerConfigurationHash FROM search_index_state WHERE indexKind = 'fts'"
            ),
                row["analyzerVersion"] == SearchDocumentsMigration.analyzerVersion,
                row["analyzerConfigurationHash"] == configuration.configurationHash
            else {
                throw SearchIndexError.analyzerMismatch
            }
            return configuration
        }
    }

    func needsRebuild(phase: String?, checksDivergence: Bool) async throws -> Bool {
        guard phase == "ready" else { return true }
        guard checksDivergence else { return false }
        let isDiverged = try await dbQueue.read { db in
            try Bool.fetchOne(
                db,
                sql: """
                SELECT EXISTS(
                    SELECT 1 FROM search_documents
                    LEFT JOIN search_documents_fts ON search_documents_fts.rowid = search_documents.id
                    WHERE search_documents_fts.rowid IS NULL
                ) OR EXISTS(
                    SELECT 1 FROM search_documents_fts
                    LEFT JOIN search_documents ON search_documents.id = search_documents_fts.rowid
                    WHERE search_documents.id IS NULL
                )
                """
            ) ?? false
        }
        try await dbQueue.write { db in
            try db.execute(
                sql: "UPDATE search_index_state SET lastIntegrityCheckAt = ?, updatedAt = ? WHERE indexKind = 'fts'",
                arguments: [Date(), Date()]
            )
        }
        guard isDiverged else { return false }
        try await dbQueue.write { db in
            try db.execute(
                sql: """
                UPDATE search_index_state
                SET indexGeneration = indexGeneration + 1, phase = 'pending', updatedAt = ?
                WHERE indexKind = 'fts'
                """,
                arguments: [Date()]
            )
        }
        return true
    }

    func rebuild(checkCanContinue: @Sendable () async throws -> Void) async throws {
        let generation = try await beginRebuild()

        let projectIDs = try await dbQueue.read { db in
            try UUID.fetchAll(db, sql: "SELECT id FROM projects ORDER BY rowid")
        }
        for id in projectIDs {
            try await checkCanContinue()
            try await indexProject(id: id, generation: generation)
            try await incrementRebuildProgress()
        }

        let meetingIDs = try await dbQueue.read { db in
            try UUID.fetchAll(db, sql: "SELECT id FROM meetings ORDER BY rowid")
        }
        for id in meetingIDs {
            try await checkCanContinue()
            try await indexMeeting(id: id, generation: generation)
            try await incrementRebuildProgress()
        }

        let screenshotIDs = try await dbQueue.read { db in
            try UUID.fetchAll(
                db,
                sql: "SELECT id FROM meeting_images WHERE ocrText IS NOT NULL AND caption IS NOT NULL ORDER BY id"
            )
        }
        for id in screenshotIDs {
            try await checkCanContinue()
            try await indexScreenshot(id: id, generation: generation)
            try await incrementRebuildProgress()
        }

        let chatIDs = try await dbQueue.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM chat_threads ORDER BY id")
        }
        for threadID in chatIDs {
            try await checkCanContinue()
            if let id = UUID(uuidString: threadID) {
                try await dbQueue.write { try indexChatDocument(id: id, in: $0) }
            }
            try await incrementRebuildProgress()
        }

        var lastChatItemRowID: Int64 = 0
        while true {
            try await checkCanContinue()
            let items = try await dbQueue.read { [lastChatItemRowID] db in
                try Row.fetchAll(db, sql: """
                SELECT rowid, id FROM chat_items WHERE rowid > ? AND \(ChatItemRecord.messagePredicate()) ORDER BY rowid LIMIT 100
                """, arguments: [lastChatItemRowID]).map { (rowID: $0["rowid"] as Int64, id: $0["id"] as UUID) }
            }
            guard !items.isEmpty else { break }
            for item in items {
                try await checkCanContinue()
                let id = item.id
                try await dbQueue.write { try indexChatItemDocument(id: id, in: $0) }
                try await incrementRebuildProgress()
            }
            lastChatItemRowID = items.last?.rowID ?? lastChatItemRowID
        }

        try await removeDocumentsOlderThan(generation: generation)
        try await removeOrphanedFTSRows()
        try await dbQueue.write { db in
            try db.execute(sql: "INSERT INTO search_documents_fts(search_documents_fts) VALUES('integrity-check')")
            try db.execute(
                sql: """
                UPDATE search_index_state
                SET phase = 'ready', indexRevision = indexRevision + 1,
                    completedCount = totalCount, lastErrorCode = NULL,
                    lastIntegrityCheckAt = ?, updatedAt = ?
                WHERE indexKind = 'fts'
                """,
                arguments: [Date(), Date()]
            )
        }
    }

    func requestRebuild() async throws {
        try await dbQueue.write { db in
            try SearchIndexStore.enqueueRebuild(in: db)
        }
    }

    func changeSearchDictionaries(_ configuration: DictionaryConfiguration) async throws {
        try await dbQueue.write { db in
            try db.execute(sql: """
            UPDATE search_dictionary_configuration
            SET dictionaryPath = ?, userDictionaryPath = ?, userDictionaryName = ? WHERE id = 1;
            """, arguments: [configuration.dictionaryPath, configuration.userDictionaryPath, configuration.userDictionaryName])
            try db.execute(sql: """
            UPDATE search_index_state
            SET analyzerConfigurationHash = ?, indexRevision = indexRevision + 1 WHERE indexKind = 'fts'
            """, arguments: [configuration.configurationHash])
            try SearchIndexStore.enqueueRebuild(in: db)
        }
    }

    static func prepare(_ configuration: DictionaryConfiguration) throws -> PreparedDictionary {
        try configuration.prepare()
    }

    private func beginRebuild() async throws -> Int {
        try await dbQueue.write { db in
            let generation = try Int.fetchOne(
                db,
                sql: "SELECT indexGeneration FROM search_index_state WHERE indexKind = 'fts'"
            ) ?? 1
            let total = try Int.fetchOne(
                db,
                sql: """
                SELECT (SELECT COUNT(*) FROM meetings)
                     + (SELECT COUNT(*) FROM projects)
                     + (SELECT COUNT(*) FROM chat_threads)
                     + (SELECT COUNT(*) FROM chat_items WHERE \(ChatItemRecord.messagePredicate()))
                     + (SELECT COUNT(*) FROM meeting_images WHERE ocrText IS NOT NULL AND caption IS NOT NULL)
                """
            ) ?? 0
            try db.execute(
                sql: """
                UPDATE search_index_state
                SET phase = 'metadata', totalCount = ?, completedCount = 0,
                    lastErrorCode = NULL, updatedAt = ? WHERE indexKind = 'fts'
                """,
                arguments: [total, Date()]
            )
            return generation
        }
    }

}
