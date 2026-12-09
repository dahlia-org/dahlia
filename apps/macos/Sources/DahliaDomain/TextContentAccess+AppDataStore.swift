import DahliaFoundation
import Foundation

package extension TextContentAccess {
    static func withContent<T: Sendable>(
        meetingId: UUID,
        entities: Set<TextContentEntity> = [.summary, .transcript],
        dbQueue: AppDataStore,
        operation: @Sendable () async throws -> T
    ) async throws -> T {
        try await withContent(meetingId: meetingId, entities: entities, dbQueue: dbQueue.writer, operation: operation)
    }
}
