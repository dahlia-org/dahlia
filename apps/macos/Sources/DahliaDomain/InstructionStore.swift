import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package struct InstructionStore: Sendable {
    private let dbQueue: any WriteDatabase

    package init(database: any WriteDatabase) { dbQueue = database }

    package func fetchInstructions(workspaceId: UUID) throws -> [InstructionRecord] {
        try dbQueue.read { db in
            try InstructionRecord
                .filter(Column("workspace_id") == workspaceId)
                .order(Column("name").asc)
                .fetchAll(db)
        }
    }

    package func fetchInstruction(id: UUID) throws -> InstructionRecord? {
        try dbQueue.read { db in
            try InstructionRecord.fetchOne(db, key: id)
        }
    }

    @concurrent
    package func createInstruction(workspaceId: UUID, name: String, content: String) async throws -> InstructionRecord {
        try await dbQueue.write { db in
            let now = Date()
            let record = InstructionRecord(
                id: .v7(),
                workspaceId: workspaceId,
                name: name,
                content: content,
                createdAt: now,
                updatedAt: now
            )
            try record.insert(db)
            return record
        }
    }

    @concurrent
    package func updateInstruction(id: UUID, name: String, content: String) async throws {
        try await dbQueue.write { db in
            guard var record = try InstructionRecord.fetchOne(db, key: id) else { return }
            record.name = name
            record.content = content
            record.updatedAt = Date()
            try record.update(db)
        }
    }

    @concurrent
    package func deleteInstruction(id: UUID) async throws {
        try await dbQueue.write { db in
            _ = try InstructionRecord.deleteOne(db, key: id)
        }
    }

}
