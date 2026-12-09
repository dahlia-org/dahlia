import DahliaFoundation
import Foundation

package extension MeetingSearchJudgmentService {
    static func generateJudgments(workspaceID: UUID, dbQueue: AppDataStore) async throws -> MeetingSearchJudgmentList {
        try await generateJudgments(workspaceID: workspaceID, dbQueue: dbQueue.writer)
    }
}
