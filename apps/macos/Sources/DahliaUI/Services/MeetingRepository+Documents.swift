import DahliaDomain
import Foundation

package extension MeetingRepository {
    nonisolated func transferAndDeleteWorkspace(id: UUID, destinationID: UUID) async throws {
        try await DocumentEditorModel.finishLocalSaves(databaseID: databaseIdentity)
        try await transferWorkspaceAfterLocalSaves(id: id, destinationID: destinationID)
    }
}
