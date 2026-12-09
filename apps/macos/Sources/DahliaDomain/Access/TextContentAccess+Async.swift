import DahliaFoundation
import DahliaStorage
import Foundation
import GRDB

package extension TextContentAccess {
    static func ensure(entity: TextContentEntity, id: UUID, dbQueue: any WriteDatabase) async throws {
        try Task.checkCancellation()
        guard try await dbQueue.read({ (try? requireComplete(entity: entity, id: id, in: $0)) != nil }) else {
            throw TextContentError.unavailable
        }
    }

    static func withContent<T: Sendable>(
        meetingId: UUID,
        entities: Set<TextContentEntity> = [.summary, .transcript],
        dbQueue: any WriteDatabase,
        operation: @Sendable () async throws -> T
    ) async throws -> T {
        for entity in entities {
            try await ensure(entity: entity, id: meetingId, dbQueue: dbQueue)
        }
        return try await operation()
    }
}
