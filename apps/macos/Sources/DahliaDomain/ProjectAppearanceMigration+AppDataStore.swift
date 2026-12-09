import DahliaFoundation
import Foundation

package extension ProjectAppearanceMigration {
    static func migrate(_ saved: [String: ProjectAppearance], workspaceId: UUID, dbQueue: AppDataStore) async throws -> Set<String> {
        try await migrate(saved, workspaceId: workspaceId, dbQueue: dbQueue.writer)
    }
}
