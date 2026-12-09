import DahliaFoundation
import Foundation

package extension WorkspaceSummaryPathSynchronizer {
    init(dbQueue: AppDataStore, workspaceId: UUID) {
        self.init(dbQueue: dbQueue.writer, workspaceId: workspaceId)
    }
}
