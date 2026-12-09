import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

extension DocumentPersistence {
    package func append(
        meetingID: UUID,
        update: String,
        local: Bool,
        orphan: OrphanContext? = nil,
        privateOnly: Bool = false,
        restoreDraft: Bool = false,
        recovery: String? = nil
    ) async throws {
        guard update.utf8.count <= DocumentLimits.encodedUpdateBytes,
              let bytes = Data(base64Encoded: update), bytes.count <= DocumentLimits.stateBytes else { throw DocumentCoreError.invalidCommand }
        try Self.validateRecovery(recovery, local: local)
        while true {
            let cached = baselines
            let source = try await dbQueue.read { db -> (DocumentRecord?, [DocumentUpdateRecord], Int64, (allowed: Bool, after: Int64)) in
                let record = try DocumentRecord.notes(in: db, meetingID: meetingID)
                let after = Self.readSequence(record, cached: record.flatMap { cached[$0.id] })
                let updates = try DocumentUpdateRecord.filter(Column("documentId") == record?.id)
                    .filter(Column("id") > after).order(Column("id")).fetchAll(db)
                let latest = try Int64.fetchOne(db, sql: "SELECT max(id) FROM document_updates WHERE documentId = ?", arguments: [record?.id]) ?? 0
                var prerequisite = updates
                if restoreDraft, let orphan {
                    prerequisite += try String.fetchAll(db, sql: """
                    SELECT value FROM document_local_archives a, json_each(a.payload, '$.updates')
                    WHERE a.id = ? AND a.workspace_id = ? AND a.meetingId = ?
                    """, arguments: [meetingID, orphan.workspaceID, meetingID]).map {
                        DocumentUpdateRecord(
                            documentId: record?.id ?? meetingID,
                            payload: $0,
                            pending: false,
                            createdAt: Date()
                        )
                    }
                }
                let meeting = try MeetingRecord.fetchOne(db, key: meetingID)
                let hasWorkspace = try meeting.map { try WorkspaceRecord.exists(db, key: $0.workspaceId) } ?? false
                let moved = orphan.map { $0.workspaceID != meeting?.workspaceId } ?? false
                return (
                    record,
                    prerequisite,
                    latest,
                    (!privateOnly && hasWorkspace && (!local || !moved), after)
                )
            }
            let entries = source.1.compactMap { entry in entry.id.map { DocumentCoreCommand.Pending(sequence: $0, update: entry.payload) } }
            let prerequisites = source.1.filter { $0.id == nil }.map(\.payload)
            var removed: [DocumentBlock] = []
            if source.3.allowed {
                let command = runtimeCommand(
                    record: source.0,
                    updates: entries,
                    draft: update,
                    local: local,
                    lightweight: true,
                    after: source.3.after,
                    prerequisites: prerequisites
                )
                let result = try await processReloadingRuntime(command, record: source.0)
                removed = result.removed
            }
            let preserved = removed
            let automaticRecovery = try preserved.isEmpty ? nil : String(decoding: JSONEncoder().encode(preserved), as: UTF8.self)
            do {
                let privateCopy = try await dbQueue.write { db -> Bool in
                    try Self.commitAppend(
                        in: db,
                        meetingID: meetingID,
                        update: update,
                        local: local,
                        orphan: orphan,
                        privateOnly: privateOnly,
                        restoreDraft: restoreDraft,
                        recoveries: (recovery, automaticRecovery),
                        source: source
                    )
                }
                if privateCopy { throw DocumentCoreError.editPreservedPrivately }
                await commitRuntime(record: source.0, updates: entries, draft: update, prerequisites: prerequisites)
                return
            } catch AppendRetry.changed {
                await rollbackAppendRuntime(record: source.0, meetingID: meetingID)
                try Task.checkCancellation()
            } catch {
                await rollbackAppendRuntime(record: source.0, meetingID: meetingID)
                throw error
            }
        }
    }

    private nonisolated static func commitAppend(
        in db: Database,
        meetingID: UUID,
        update: String,
        local: Bool,
        orphan: OrphanContext?,
        privateOnly: Bool,
        restoreDraft: Bool,
        recoveries: (String?, String?),
        source: (DocumentRecord?, [DocumentUpdateRecord], Int64, (allowed: Bool, after: Int64))
    ) throws -> Bool {
        let (recovery, automaticRecovery) = recoveries
        guard !privateOnly, let meeting = try MeetingRecord.fetchOne(db, key: meetingID),
              try WorkspaceRecord.exists(db, key: meeting.workspaceId) else {
            try archiveOrphanAppend(in: db, meetingID: meetingID, update: update, local: local, orphan: orphan, recovery: recovery)
            return true
        }
        // An editor opened before a move must never publish its old private CRDT into the new workspace.
        let moved = orphan.map { $0.workspaceID != meeting.workspaceId } ?? false
        if local, moved {
            try DocumentRetention.archiveBeforeRemoteDeletion(
                meetingID: meetingID,
                rejectedUpdate: update,
                rejectedRecovery: recovery,
                in: db
            )
            return true
        }
        let existing = try DocumentRecord.notes(in: db, meetingID: meetingID)
        let latest = try Int64
            .fetchOne(db, sql: "SELECT max(id) FROM document_updates WHERE documentId = ?", arguments: [existing?.id]) ?? 0
        guard source.3.allowed, existing?.id == source.0?.id, existing?.checkpointSequence == source.0?.checkpointSequence,
              existing?.checkpoint == source.0?.checkpoint,
              existing?.generation == source.0?.generation, latest == source.2 else { throw AppendRetry.changed }
        if let existing, !existing.resident { throw DocumentCoreError.unavailable }
        let now = Date()
        if try DocumentRecord.notes(in: db, meetingID: meetingID) == nil {
            try DocumentRecord(
                id: .v7(),
                workspaceId: meeting.workspaceId,
                meetingId: meetingID,
                checkpoint: "AAA=",
                createdAt: now,
                updatedAt: now
            ).insert(db)
        }
        guard let document = try DocumentRecord.notes(in: db, meetingID: meetingID) else { throw DocumentCoreError.unavailable }
        if local, restoreDraft, let orphan, orphan.meetingID == meetingID {
            // A resolved draft's next delta can reference structs already saved in its private archive.
            // Replay those prerequisites only after the original account/Workspace checks above.
            try db.execute(sql: """
            INSERT INTO document_updates(documentId, payload, pending, createdAt)
            SELECT ?, value, ?, ? FROM document_local_archives a, json_each(a.payload, '$.updates')
            WHERE a.id = ? AND a.workspace_id = ? AND a.meetingId = ?
            """, arguments: [document.id, false, now, meetingID, orphan.workspaceID, meetingID])
        }
        var record = DocumentUpdateRecord(
            documentId: document.id,
            payload: update,
            pending: false,
            createdAt: now
        )
        try record.insert(db)
        if let recovery {
            try DocumentRecoveryRecord(
                id: .v7(),
                documentId: document.id,
                blocksJSON: recovery,
                reason: "concurrent_delete",
                pending: false,
                createdAt: now
            )
            .insert(db)
        }
        if let automaticRecovery {
            try DocumentRecoveryRecord(
                id: .v7(),
                documentId: document.id,
                blocksJSON: automaticRecovery,
                reason: local ? "deleted" : "concurrent_delete",
                pending: false,
                createdAt: now
            ).insert(db)
        }
        try db.execute(sql: "UPDATE documents SET recoverySequence = ? WHERE id = ?", arguments: [record.id, document.id])
        if local {
            try db.execute(
                sql: "UPDATE documents SET locallyEdited = 1, updatedAt = ?, lastAccessedAt = ? WHERE id = ?",
                arguments: [now, now, document.id]
            )
        }
        return false
    }

    private nonisolated static func validateRecovery(_ recovery: String?, local: Bool) throws {
        if let recovery {
            guard local, recovery.utf8.count <= DocumentLimits.stateBytes * 3 else { throw DocumentCoreError.invalidCommand }
            let blocks = try JSONDecoder().decode([DocumentBlock].self, from: Data(recovery.utf8))
            guard !blocks.isEmpty, blocks.count <= 50000,
                  blocks.allSatisfy({
                      $0.id.utf16.count <= 128 && ["paragraph", "heading", "codeBlock"].contains($0.type) && $0.text.utf16.count <= 2_000_000
                  })
            else { throw DocumentCoreError.invalidCommand }
        }
    }

    private nonisolated static func archiveOrphanAppend(
        in db: Database, meetingID: UUID, update: String, local: Bool, orphan: OrphanContext?, recovery: String?
    ) throws {
        guard local, let orphan, orphan.meetingID == meetingID,
              try WorkspaceRecord.fetchOne(db, key: orphan.workspaceID) != nil else { throw DocumentCoreError.unavailable }
        try db.execute(sql: """
        INSERT INTO document_local_archives (id, workspace_id, meetingId, name, payload, createdAt)
        VALUES (?, ?, ?, ?, json_object('checkpoint', NULL, 'updates', json_array(?), 'copies', json_array(), 'recoveries', json_array(), 'legacy', NULL), ?)
        ON CONFLICT(id) DO UPDATE SET payload = json_insert(payload, '$.updates[#]', ?)
        WHERE workspace_id = ? AND meetingId = ?
        """, arguments: [
            meetingID,
            orphan.workspaceID,
            meetingID,
            orphan.name,
            update,
            Date(),
            update,
            orphan.workspaceID,
            meetingID,
        ])
        guard db.changesCount > 0 else { throw DocumentCoreError.unavailable }
        if let recovery {
            try db.execute(
                sql: "UPDATE document_local_archives SET payload = json_insert(payload, '$.recoveries[#]', json(?)) WHERE id = ?",
                arguments: [recovery, meetingID]
            )
        }
    }

    private func rollbackAppendRuntime(record: DocumentRecord?, meetingID: UUID) async {
        if record != nil { _ = try? await process(runtimeCommand(record: record, updates: [], lightweight: true, action: "rollback")) }
        baselines[record?.id ?? meetingID] = nil
    }

}
