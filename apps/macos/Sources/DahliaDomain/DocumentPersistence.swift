import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

/// Each editor or workflow owns its persistence runtime; SQLite resolves concurrent durable updates.
package actor DocumentPersistence {
    typealias Baseline = (String, String, Int64)
    var baselines: [UUID: Baseline] = [:]
    func runtimeCommand(
        record: DocumentRecord?,
        updates: [DocumentCoreCommand.Pending],
        draft: String? = nil,
        local: Bool = false,
        lightweight: Bool = false,
        action: String? = nil,
        after: Int64? = nil,
        prerequisites: [String] = []
    ) -> DocumentCoreCommand {
        guard let record else { return DocumentCoreCommand(
            updates: updates.map(\.update) + prerequisites + (draft.map { [$0] } ?? []),
            local: local,
            lightweight: lightweight
        ) }
        let baseline = "\(record.checkpointSequence)/\(record.generation?.uuidString ?? "local")"
        if baselines[record.id] == nil, baselines.count >= 16, let oldest = baselines.keys.first { baselines[oldest] = nil }
        let known = baselines[record.id]
        let checkpoint = known?.0 == baseline && known?.1 == record.checkpoint ? nil : record.checkpoint
        baselines[record.id] = (baseline, record.checkpoint, checkpoint == nil ? known!.2 : record.checkpointSequence)
        return DocumentCoreCommand(
            checkpoint: checkpoint,
            local: local,
            lightweight: lightweight,
            runtime: .init(
                key: record.id.uuidString,
                baseline: baseline,
                entries: updates,
                recoveryThrough: record.recoverySequence,
                after: after ?? record.checkpointSequence,
                prerequisites: prerequisites,
                draft: draft,
                action: action
            )
        )
    }

    nonisolated static func readSequence(_ record: DocumentRecord?, cached: Baseline?) -> Int64 {
        guard let record else { return 0 }
        let baseline = "\(record.checkpointSequence)/\(record.generation?.uuidString ?? "local")"
        return cached?.0 == baseline && cached?.1 == record.checkpoint ? cached!.2 : record.checkpointSequence
    }

    func process(_ command: DocumentCoreCommand) async throws -> DocumentCoreResult {
        let result = try await core.process(command)
        if let runtime = command.runtime, let id = UUID(uuidString: runtime.key), let known = baselines[id], known.0 == runtime.baseline {
            baselines[id] = (known.0, known.1, max(known.2, result.runtimeThrough ?? 0))
        }
        return result
    }

    func processReloadingRuntime(_ command: DocumentCoreCommand, record: DocumentRecord?) async throws -> DocumentCoreResult {
        do {
            return try await process(command)
        } catch DocumentCoreError.unavailable {}
        guard let record else { return try await process(command) }
        var reloaded = command
        reloaded.checkpoint = record.checkpoint
        reloaded.runtime?.after = record.checkpointSequence
        reloaded.runtime?.entries = try await dbQueue.read { db in
            try DocumentUpdateRecord.filter(Column("documentId") == record.id)
                .filter(Column("id") > record.checkpointSequence).order(Column("id")).fetchAll(db)
                .compactMap { row in row.id.map { DocumentCoreCommand.Pending(sequence: $0, update: row.payload) } }
        }
        return try await process(reloaded)
    }

    func commitRuntime(record: DocumentRecord?, updates: [DocumentCoreCommand.Pending], draft: String, prerequisites: [String] = []) async {
        guard let record else { return }
        // SQLite is already committed. An evicted or failed cache must reload, never report the durable save as failed.
        do { _ = try await process(runtimeCommand(
            record: record,
            updates: updates,
            draft: draft,
            lightweight: true,
            action: "commit",
            prerequisites: prerequisites
        )) } catch { baselines[record.id] = nil }
    }

    package struct OrphanContext: Sendable {
        package let workspaceID: UUID
        package let meetingID: UUID
        package let name: String

        package init(workspaceID: UUID, meetingID: UUID, name: String) {
            self.workspaceID = workspaceID
            self.meetingID = meetingID
            self.name = name
        }
    }

    package let dbQueue: any DatabaseWriter
    private let core: DocumentCoreWorker
    package nonisolated var databaseIdentity: ObjectIdentifier { ObjectIdentifier(dbQueue) }

    package init(dbQueue: any DatabaseWriter, coreScriptURL: URL?) {
        self.dbQueue = dbQueue
        core = DocumentCoreWorker(scriptURL: coreScriptURL)
    }

    deinit { core.stop() }

    package func prepare(meetingID: UUID) async throws -> DocumentCoreResult {
        let legacy = try await dbQueue.read { db -> MeetingNoteRecord? in
            guard try DocumentRecord.notes(in: db, meetingID: meetingID) == nil,
                  let meeting = try MeetingRecord.fetchOne(db, key: meetingID),
                  try WorkspaceRecord.exists(db, key: meeting.workspaceId) else { return nil }
            return try MeetingNoteRecord.fetchOne(db, key: meetingID)
        }
        if let legacy {
            let converted = try await process(DocumentCoreCommand(text: legacy.text))
            try await dbQueue.write { db in
                guard try DocumentRecord.notes(in: db, meetingID: meetingID) == nil,
                      let meeting = try MeetingRecord.fetchOne(db, key: meetingID),
                      try WorkspaceRecord.exists(db, key: meeting.workspaceId) else { return }
                try DocumentRecord(
                    id: .v7(),
                    workspaceId: meeting.workspaceId,
                    meetingId: meetingID,
                    checkpoint: converted.checkpoint,
                    text: converted.projection.text,
                    createdAt: legacy.createdAt,
                    updatedAt: legacy.updatedAt
                ).insert(db)
                try db.execute(sql: "INSERT OR IGNORE INTO document_legacy_imports VALUES (?, ?)", arguments: [meetingID, Date()])
            }
        }
        return try await materialize(meetingID: meetingID)
    }

    package func recoverEditor(meetingID: UUID, orphan: OrphanContext?) async throws -> DocumentCoreResult {
        let archive = try await dbQueue.read { db -> (String?, [String])? in
            guard let orphan, orphan.meetingID == meetingID,
                  try MeetingRecord.fetchOne(db, key: meetingID) == nil else { return nil }
            guard let row = try Row.fetchOne(db, sql: """
            SELECT json_extract(payload, '$.checkpoint') AS checkpoint FROM document_local_archives
            WHERE id = ? AND workspace_id = ? AND meetingId = ?
            """, arguments: [meetingID, orphan.workspaceID, meetingID]) else { return nil }
            let updates = try String.fetchAll(db, sql: """
            SELECT value FROM document_local_archives a, json_each(a.payload, '$.updates')
            WHERE a.id = ? AND a.workspace_id = ? AND a.meetingId = ? ORDER BY CAST(json_each.key AS INTEGER)
            """, arguments: [meetingID, orphan.workspaceID, meetingID])
            return (row["checkpoint"], updates)
        }
        if let archive { return try await process(DocumentCoreCommand(checkpoint: archive.0, updates: archive.1)) }
        return try await prepare(meetingID: meetingID)
    }

    enum AppendRetry: Error { case changed }

    /// Validate off MainActor, then atomically commit only against the validated causal snapshot.
    package func materialize(meetingID: UUID, compact: Bool = false) async throws -> DocumentCoreResult {
        try await materialize(reference: .notes(meetingID), compact: compact)
    }

    package func materialize(documentID: UUID, compact: Bool = false) async throws -> DocumentCoreResult {
        try await materialize(reference: .document(documentID), compact: compact)
    }

    private enum Reference: Sendable {
        case notes(UUID), document(UUID)
        package func load(in db: Database) throws -> DocumentRecord? {
            switch self {
            case let .notes(id): try DocumentRecord.notes(in: db, meetingID: id)
            case let .document(id): try DocumentRecord.fetchOne(db, key: id)
            }
        }
    }

    private func materialize(reference: Reference, compact: Bool) async throws -> DocumentCoreResult {
        while true {
            let source = try await dbQueue.read { db -> (DocumentRecord?, [DocumentUpdateRecord], Bool) in
                let record = try reference.load(in: db)
                let updates = try DocumentUpdateRecord.filter(Column("documentId") == record?.id)
                    .filter(Column("id") > (record?.checkpointSequence ?? 0)).order(Column("id")).fetchAll(db)
                return (record, updates, true)
            }
            if let record = source.0, !record.resident { throw DocumentCoreError.unavailable }
            if let record = source.0, record.schemaVersion != 2 { throw DocumentCoreError.unsupportedSchema }
            var command = source.2 || compact ? DocumentCoreCommand(
                checkpoint: source.0?.checkpoint, updates: source.1.map(\.payload),
                purgeBefore: source.2 ? Date().addingTimeInterval(-86400).timeIntervalSince1970 * 1000 : nil
            ) : runtimeCommand(record: source.0, updates: source.1.compactMap { row in row.id.map { .init(sequence: $0, update: row.payload) } })
            let result: DocumentCoreResult
            do { result = try await process(command) } catch DocumentCoreError.unavailable { command.checkpoint = source.0?.checkpoint
                result = try await process(command)
            }
            guard let record = source.0 else { return result }
            let through = source.1.last?.id ?? record.checkpointSequence
            let purged = result.purged == true
            if !compact, !purged, source.1.isEmpty, record.projectionSequence == through { return result }
            let recoveryJSON = try result.removed.isEmpty || through <= record.recoverySequence ? nil : String(
                decoding: JSONEncoder().encode(result.removed),
                as: UTF8.self
            )
            let committed = try await dbQueue.write { db -> Bool in
                guard let current = try reference.load(in: db),
                      current.id == record.id,
                      current.checkpointSequence == record.checkpointSequence,
                      current.checkpoint == record.checkpoint,
                      current.generation == record.generation,
                      current.workspaceId == record.workspaceId,
                      try WorkspaceRecord.exists(db, key: current.workspaceId) else { return false }
                if purged {
                    let latest = try Int64.fetchOne(db, sql: "SELECT max(id) FROM document_updates WHERE documentId = ?", arguments: [record.id]) ?? 0
                    guard latest <= through else { return false }
                }
                let pending = try Bool.fetchOne(
                    db,
                    sql: "SELECT EXISTS(SELECT 1 FROM document_updates WHERE documentId = ? AND pending = 1)",
                    arguments: [record.id]
                ) == true
                let preservesRecovery = recoveryJSON != nil && (source.2 || pending)
                if preservesRecovery, let recoveryJSON {
                    try DocumentRecoveryRecord(
                        id: .v7(),
                        documentId: record.id,
                        blocksJSON: recoveryJSON,
                        reason: "deleted",
                        pending: !source.2,
                        createdAt: Date()
                    ).insert(db)
                }
                // The checkpoint includes exactly `through`. Later durable appends remain in the log.
                let recording = try RecordingSessionRecord.hasActiveRecording(workspaceId: record.workspaceId, in: db)
                // A Server replica must also preserve unsent deletions before compaction or conversion to Local.
                // The checkpoint, not the projection watermark, is the recovery's atomic causal baseline.
                if compact || purged || (source.1.count >= 32 && !recording) {
                    try db.execute(
                        sql: "UPDATE documents SET checkpoint = ?, checkpointSequence = ?, projectionSequence = ?, recoverySequence = ?, text = ? WHERE id = ?",
                        arguments: [result.checkpoint, through, through, through, result.projection.text, record.id]
                    )
                    try db.execute(
                        sql: "DELETE FROM document_updates WHERE documentId = ? AND id <= ? AND pending = 0",
                        arguments: [record.id, through]
                    )
                } else {
                    try db.execute(
                        sql: "UPDATE documents SET projectionSequence = ?, recoverySequence = ?, text = ? WHERE id = ?",
                        arguments: [through, through, result.projection.text, record.id]
                    )
                }
                return true
            }
            if committed { return result }
            try Task.checkCancellation()
        }
    }

    package func editorState(meetingID: UUID, vector: String) async throws -> DocumentCoreResult {
        let cached = baselines
        let source = try await dbQueue.read { db -> (DocumentRecord, [DocumentCoreCommand.Pending], Int64) in
            guard let record = try DocumentRecord.notes(in: db, meetingID: meetingID) else { throw DocumentCoreError.unavailable }
            let after = Self.readSequence(record, cached: cached[record.id])
            let updates = try DocumentUpdateRecord.filter(Column("documentId") == record.id)
                .filter(Column("id") > after).order(Column("id")).fetchAll(db)
            return (record, updates.compactMap { row in row.id.map { .init(sequence: $0, update: row.payload) } }, after)
        }
        var command = runtimeCommand(record: source.0, updates: source.1, lightweight: true, after: source.2)
        command.vector = vector
        return try await processReloadingRuntime(command, record: source.0)
    }

    package func insertRecoveredText(meetingID: UUID, text: String) async throws {
        let before = try await materialize(meetingID: meetingID)
        let result = try await process(DocumentCoreCommand(checkpoint: before.checkpoint, text: text, vector: before.vector))
        try await append(meetingID: meetingID, update: result.update, local: true)
    }

    package func legacyImport(text: String) async throws -> String {
        try await process(DocumentCoreCommand(text: text)).checkpoint
    }

    package struct RecoveryPage: Sendable {
        package var records: [DocumentRecoveryRecord]
        package var previews: [UUID: String]
        package var next: Int64?

        package init(records: [DocumentRecoveryRecord], previews: [UUID: String], next: Int64? = nil) {
            self.records = records
            self.previews = previews
            self.next = next
        }
    }

    package func recoveryPage(meetingID: UUID, before: Int64? = nil) async throws -> RecoveryPage {
        let source = try await dbQueue.read { db -> ([DocumentRecoveryRecord], Int64?) in
            let id = try DocumentRecord.notes(in: db, meetingID: meetingID)?.id
            let candidates = try Row.fetchAll(
                db,
                sql: "SELECT rowid, length(cast(blocksJSON AS BLOB)) AS bytes FROM document_recoveries WHERE documentId = ? AND rowid < ? ORDER BY rowid DESC LIMIT 101",
                arguments: [id, before ?? Int64.max]
            )
            var selected: [Int64] = [], bytes = 0
            for row in candidates {
                let size: Int = row["bytes"]
                if !selected.isEmpty, selected.count >= 100 || bytes + size > 6 * 1024 * 1024 { break }
                selected.append(row["rowid"])
                bytes += size
            }
            let records = try selected.map {
                try DocumentRecoveryRecord.fetchOne(
                    db,
                    sql: "SELECT * FROM document_recoveries WHERE documentId = ? AND rowid = ?",
                    arguments: [id, $0]
                )!
            }
            return (records, candidates.count > selected.count ? selected.last : nil)
        }
        let previews = try Dictionary(uniqueKeysWithValues: source.0.map { record in
            let blocks = try JSONDecoder().decode([DocumentBlock].self, from: Data(record.blocksJSON.utf8))
            return (record.id, String(blocks.map(\.text).joined(separator: "\n").prefix(2000)))
        })
        return RecoveryPage(records: source.0, previews: previews, next: source.1)
    }

    package func recoveryText(id: UUID) async throws -> String {
        guard let record = try await dbQueue.read({ try DocumentRecoveryRecord.fetchOne($0, key: id) }) else { throw DocumentCoreError.unavailable }
        return try JSONDecoder().decode([DocumentBlock].self, from: Data(record.blocksJSON.utf8)).map(\.text).joined(separator: "\n")
    }

    package func recoveries(meetingID: UUID) async throws -> ([DocumentRecoveryRecord], [UUID: String]) {
        let page = try await recoveryPage(meetingID: meetingID)
        return (page.records, page.previews)
    }

    package func archives(workspaceID: UUID) async throws -> [(UUID, String, String)] {
        struct Payload: Decodable {
            let checkpoint: String?
            let updates: [String]
            let copies: [String]
            let recoveries: [[DocumentBlock]]
            let legacy: String?
        }
        let records = try await dbQueue.read { db in
            try DocumentLocalArchiveRecord.filter(Column("workspace_id") == workspaceID).order(Column("createdAt").desc).fetchAll(db)
        }
        var result: [(UUID, String, String)] = []
        for record in records {
            let payload = try JSONDecoder().decode(Payload.self, from: Data(record.payload.utf8))
            var text: String
            do {
                text = try await process(DocumentCoreCommand(checkpoint: payload.checkpoint, updates: payload.updates)).projection.text
            } catch DocumentCoreError.unsupportedSchema {
                text = L10n.documentUnsupportedSchema
            } catch {
                text = L10n.documentSaveFailed
            }
            for copy in payload.copies {
                // A late edit can depend on the pre-transfer private checkpoint rather than the new shared document.
                do {
                    try await text += "\n\n" + (process(DocumentCoreCommand(checkpoint: copy, updates: payload.updates)).projection.text)
                } catch DocumentCoreError.unsupportedSchema {
                    text += "\n\n" + L10n.documentUnsupportedSchema
                } catch {
                    text += "\n\n" + L10n.documentSaveFailed
                }
            }
            text += "\n\n" + payload.recoveries.flatMap(\.self).map(\.text).joined(separator: "\n")
            if let legacy = payload.legacy { text += "\n\n" + legacy }
            result.append((record.id, record.name, text))
        }
        return result
    }

}
