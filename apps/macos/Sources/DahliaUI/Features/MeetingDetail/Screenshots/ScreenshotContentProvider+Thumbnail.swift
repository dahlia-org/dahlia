import DahliaDomain
import Foundation

package extension ScreenshotContentProvider {
    func thumbnailData(
        id: UUID,
        workspaceID: UUID,
        dbQueue: any WriteDatabase
    ) async throws -> Data? {
        let exists = try await ScreenshotReadStore(database: dbQueue).contains(id: id, workspaceID: workspaceID)
        guard exists == true else { return nil }
        return try await content(id: id, variant: .thumbnail, dbQueue: dbQueue).data
    }

}
